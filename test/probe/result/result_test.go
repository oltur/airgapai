package result

import (
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"testing"
)

func TestBlocked(t *testing.T) {
	for r, want := range map[string]bool{
		Timeout: true, NoRoute: true, Blackhole: true, DNSFailed: true,
		Reached: false, Refused: false, Resolved: false, Answered: false,
		Error("connect: invalid argument"): false, "exec-failed": false, "": false,
	} {
		if got := Blocked(r); got != want {
			t.Errorf("Blocked(%q) = %v, want %v", r, got, want)
		}
	}
}

func TestError(t *testing.T) {
	if got := Error("  boom\nmore\n"); got != "error(boom)" {
		t.Errorf("got %q", got)
	}
}

// The shell tests cannot import these names, so each result they expect from the probe must be one.
func TestShellExpectsKnownNames(t *testing.T) {
	expect := regexp.MustCompile(`(?:result|held) "[^"]*" ([a-z-]+) "\$\(probe `)
	var files []string
	for _, pattern := range []string{"../../*.sh", "../../../demo/*.sh"} {
		matches, err := filepath.Glob(pattern)
		if err != nil {
			t.Fatal(err)
		}
		files = append(files, matches...)
	}
	found := 0
	for _, file := range files {
		data, err := os.ReadFile(file)
		if err != nil {
			t.Fatal(err)
		}
		for _, m := range expect.FindAllSubmatch(data, -1) {
			found++
			if !slices.Contains(Names, string(m[1])) {
				t.Errorf("%s expects %q, which is not a probe result", file, m[1])
			}
		}
	}
	// The scripts held 43 such checks when this test was written; none found means the pattern broke.
	if found == 0 {
		t.Fatal("no probe expectations found in the shell tests")
	}
}
