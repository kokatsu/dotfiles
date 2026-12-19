package main

import (
	"bytes"
	"errors"
	"os"
	"os/exec"
	"testing"
)

// guard の panic 経路は os.Exit で終わるので、このテストバイナリを子プロセスとして
// 起動し、終了コードを見る。
func TestGuardPanic(t *testing.T) {
	if os.Getenv("AGENT_GUARD_PANIC") != "" {
		guard(func() { panic("boom") })
		return
	}
	cmd := exec.Command(os.Args[0], "-test.run=^TestGuardPanic$")
	cmd.Env = append(os.Environ(), "AGENT_GUARD_PANIC=1")
	var stderr bytes.Buffer
	cmd.Stderr = &stderr
	err := cmd.Run()
	var exitErr *exec.ExitError
	if !errors.As(err, &exitErr) || exitErr.ExitCode() != 2 {
		t.Fatalf("want exit 2, got %v (stderr %q)", err, stderr.String())
	}
}
