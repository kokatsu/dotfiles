package main

import (
	"os"
	"path/filepath"
	"slices"
	"strings"
)

const managedMessage = "Do not edit Home Manager managed paths directly. Edit the corresponding source in the repository's modules/home/ or config/ directory instead."

// patchPaths は apply_patch のパッチが触るパスを返す。見出しの書式は Codex の
// codex-rs/apply-patch/src/parser.rs にある。見出しは前後の空白を許すが、Update の
// hunk の中では 1 桁目が "***" の行しか見出しにならない。先頭が空白の行は変更しない
// 文脈行なので、そこに見出しの文字列があっても読まない。
func patchPaths(patch string) []string {
	var paths []string
	inUpdate := false
	for line := range strings.SplitSeq(patch, "\n") {
		if inUpdate && !strings.HasPrefix(line, "***") {
			continue
		}
		trimmed := strings.TrimSpace(line)
		if trimmed == "*** End Patch" {
			inUpdate = false
		}
		for _, marker := range []string{"*** Add File: ", "*** Update File: ", "*** Delete File: ", "*** Move to: "} {
			if path, ok := strings.CutPrefix(trimmed, marker); ok && path != "" {
				paths = append(paths, path)
				inUpdate = marker == "*** Update File: " || marker == "*** Move to: "
			}
		}
	}
	return paths
}

// patchTouchesManaged は、パッチの書き込み先が Home Manager の管理下かを返す。
// Codex はパスを字面で正規化してから書き、足りない親ディレクトリも作るので、
// ".." は symlink を解く前に畳み、存在するいちばん近い祖先で判定する。
func patchTouchesManaged(cwd, patch string) bool {
	return slices.ContainsFunc(patchPaths(patch), func(p string) bool {
		for dir := filepath.Clean(inDir(cwd, p)); ; dir = filepath.Dir(dir) {
			if resolved, ok := resolve(dir, 0); ok {
				return strings.HasPrefix(resolved, "/nix/store/")
			}
			if dir == "/" || dir == "." {
				return false
			}
		}
	})
}

// inDir は相対パスを cwd の下に置く。cwd が無ければ resolve がプロセスの作業
// ディレクトリを使う。
func inDir(cwd, path string) string {
	if cwd == "" || filepath.IsAbs(path) {
		return path
	}
	return cwd + "/" + path
}

// isManaged は、パスの全要素の symlink を解いた先が /nix/store の配下かを返す。
// ~/.config/claude/skills -> /nix/store/... のように途中のディレクトリが symlink
// でも捕まえる。mkOutOfStoreSymlink の先はリポジトリへ解決されるので通る。
func isManaged(path string) bool {
	resolved, ok := resolve(path, 0)
	return ok && strings.HasPrefix(resolved, "/nix/store/")
}

// resolve は readlink -f と同じく、最後の要素だけは存在しなくてよい。新しく
// 作るファイルも、壊れた symlink の先も、親ディレクトリを解いた位置で判定する。
// 親が解けなければ判定できる場所が無いので、ok を偽にする。
//
// symlink を解く前に filepath.Clean を通してはいけない。Abs、Dir、Join はどれも
// 字面で ".." を畳むので、"link/../x" の link が消え、symlink の先の親ではなく
// 手前のディレクトリで判定してしまう。EvalSymlinks は ".." を実際の親として扱う。
func resolve(path string, depth int) (string, bool) {
	// 循環する symlink で終わらなくならないよう、たどる回数に上限を設ける。
	if depth > 40 {
		return "", false
	}
	if !filepath.IsAbs(path) {
		wd, err := os.Getwd()
		if err != nil {
			return "", false
		}
		path = wd + "/" + path
	}
	if resolved, err := filepath.EvalSymlinks(path); err == nil {
		return resolved, true
	}
	trimmed := strings.TrimRight(path, "/")
	slash := strings.LastIndex(trimmed, "/")
	parent, base := trimmed[:slash+1], trimmed[slash+1:]
	if base == "" || base == "." || base == ".." {
		return "", false
	}
	dir, err := filepath.EvalSymlinks(parent)
	if err != nil {
		return "", false
	}
	full := filepath.Join(dir, base)
	target, err := os.Readlink(full)
	if err != nil {
		return full, true
	}
	if !filepath.IsAbs(target) {
		target = dir + "/" + target
	}
	return resolve(target, depth+1)
}
