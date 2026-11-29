package result

import (
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"strings"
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
	calls := regexp.MustCompile(`\$\(probe `)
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
		matched := expect.FindAllSubmatch(data, -1)
		// Every call of the probe helper must be in the checked form, so none is skipped unseen,
		// except in lines that only print it as info.
		n := 0
		for _, line := range strings.Split(string(data), "\n") {
			if !strings.Contains(line, `echo "info `) {
				n += len(calls.FindAllString(line, -1))
			}
		}
		if n != len(matched) {
			t.Errorf("%s calls the probe %d times outside info lines, %d in the checked form", file, n, len(matched))
		}
		for _, m := range matched {
			found++
			if !slices.Contains(ProbeNames, string(m[1])) {
				t.Errorf("%s expects %q, which the pod probe does not print", file, m[1])
			}
		}
	}
	if found == 0 {
		t.Fatal("no probe expectations found in the shell tests")
	}
}
