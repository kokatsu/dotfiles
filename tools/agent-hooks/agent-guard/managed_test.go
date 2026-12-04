package main

import (
	"os"
	"path/filepath"
	"slices"
	"testing"
)

// /nix/store の実体は要らない。壊れた symlink の先も判定の対象になるので、
// 存在しないストアパスへのリンクで足りる。
func TestIsManaged(t *testing.T) {
	dir := t.TempDir()
	link := func(name, target string) string {
		p := filepath.Join(dir, name)
		if err := os.Symlink(target, p); err != nil {
			t.Fatal(err)
		}
		return p
	}
	plain := filepath.Join(dir, "plain")
	if err := os.WriteFile(plain, nil, 0o644); err != nil {
		t.Fatal(err)
	}
	storeLink := link("storelink", "/nix/store/zzzz-nonexistent")
	storeDir := link("storedir", "/nix/store")
	repoLink := link("repolink", plain)
	chain := link("chain", storeLink)
	relative := link("relative", "storelink")
	loop := link("loop", filepath.Join(dir, "loop"))

	cases := []struct {
		path string
		want bool
	}{
		{storeLink, true},
		{filepath.Join(storeDir, "new.txt"), true},
		{chain, true},
		{relative, true},
		{repoLink, false},
		{plain, false},
		{filepath.Join(dir, "new.txt"), false},
		{filepath.Join(dir, "nodir", "new.txt"), false},
		{loop, false},
	}
	for _, c := range cases {
		if got := isManaged(c.path); got != c.want {
			t.Errorf("isManaged(%s) = %v, want %v", c.path, got, c.want)
		}
	}
}

// ".." は symlink の先の親を指す。字面で畳むと手前のディレクトリになり、
// /nix/store の配下への書き込みを見逃す。
func TestResolveDotDotAfterSymlink(t *testing.T) {
	dir, err := filepath.EvalSymlinks(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	sub := filepath.Join(dir, "real", "sub")
	if err := os.MkdirAll(sub, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(sub, filepath.Join(dir, "link")); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink("link/../target", filepath.Join(dir, "rel")); err != nil {
		t.Fatal(err)
	}
	want := filepath.Join(dir, "real", "new.txt")
	if got, ok := resolve(filepath.Join(dir, "link")+"/../new.txt", 0); !ok || got != want {
		t.Errorf("link/../new.txt resolved to %q, want %q", got, want)
	}
	want = filepath.Join(dir, "real", "target")
	if got, ok := resolve(filepath.Join(dir, "rel"), 0); !ok || got != want {
		t.Errorf("relative target link/../target resolved to %q, want %q", got, want)
	}
}

func TestPatchPaths(t *testing.T) {
	patch := "*** Begin Patch\n" +
		"*** Add File: new.txt\n+x\n" +
		"+*** Add File: added-content.txt\n" +
		"  *** Delete File: gone.txt  \n" +
		"*** Update File: /abs/old.txt\n" +
		"*** Move to: moved.txt\n@@\n-a\n+b\n" +
		" *** Add File: context-line.txt\n" +
		"*** End of File\n" +
		"@@\n *** Delete File: later-context.txt\n" +
		"*** End Patch\n"
	want := []string{"new.txt", "gone.txt", "/abs/old.txt", "moved.txt"}
	if got := patchPaths(patch); !slices.Equal(got, want) {
		t.Errorf("patchPaths = %q, want %q", got, want)
	}
}

func TestPatchTouchesManaged(t *testing.T) {
	dir := t.TempDir()
	elsewhere := t.TempDir()
	for name, target := range map[string]string{
		"storedir": "/nix/store",
		"away":     elsewhere,
		"deep":     filepath.Join(elsewhere, "sub"),
	} {
		if err := os.Symlink(target, filepath.Join(dir, name)); err != nil {
			t.Fatal(err)
		}
	}
	if err := os.Mkdir(filepath.Join(elsewhere, "sub"), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink("/nix/store", filepath.Join(elsewhere, "trap")); err != nil {
		t.Fatal(err)
	}
	add := func(path string) string { return "*** Begin Patch\n*** Add File: " + path + "\n+x\n*** End Patch" }
	cases := []struct {
		patch string
		want  bool
	}{
		{add("storedir/new.txt"), true},
		// 足りない親ディレクトリは Codex が作るので、存在する祖先で判定する
		{add("storedir/a/b/new.txt"), true},
		{add("plain/a/new.txt"), false},
		// ".." は symlink を解く前に字面で畳む。deep/.. は elsewhere ではなく dir になる
		{add("deep/../storedir/new.txt"), true},
		{add("deep/../trap/new.txt"), false},
		{add("away/trap/new.txt"), true},
		// Update の文脈行にある見出しの文字列は書き込み先ではない
		{"*** Begin Patch\n*** Update File: notes.md\n@@\n *** Add File: storedir/x\n-a\n+b\n*** End Patch", false},
	}
	for _, c := range cases {
		if got := patchTouchesManaged(dir, c.patch); got != c.want {
			t.Errorf("patchTouchesManaged(%q) = %v, want %v", c.patch, got, c.want)
		}
	}
}

func TestInDir(t *testing.T) {
	cases := []struct{ cwd, path, want string }{
		{"/repo", "a/b", "/repo/a/b"},
		{"/repo", "/abs", "/abs"},
		{"", "a", "a"},
		{"/repo", "link/../x", "/repo/link/../x"},
	}
	for _, c := range cases {
		if got := inDir(c.cwd, c.path); got != c.want {
			t.Errorf("inDir(%q, %q) = %q, want %q", c.cwd, c.path, got, c.want)
		}
	}
}
