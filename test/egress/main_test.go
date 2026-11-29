package main

import (
	"testing"

	"airgapai/probe/result"
)

func TestNodeResult(t *testing.T) {
	for out, want := range map[string]string{
		"rc=0\n":   result.Reached,
		"rc=124\n": result.Timeout,
		"bash: connect: Connection refused\nbash: line 1: /dev/tcp/10.43.0.50/5000: Connection refused\nrc=1\n": result.Refused,
		"bash: connect: No route to host\nrc=1\n":                                                       result.NoRoute,
		"bash: connect: Network is unreachable\nrc=1\n":                                                 result.NoRoute,
		"bash: connect: Invalid argument\nbash: line 1: /dev/tcp/1.1.1.1/443: Invalid argument\nrc=1\n": result.Blackhole,
		"bash: connect: Permission denied\nrc=1\n":                                                      "error(bash: connect: Permission denied)",
	} {
		if got := nodeResult(out); got != want {
			t.Errorf("nodeResult(%q) = %q, want %q", out, got, want)
		}
	}
}
