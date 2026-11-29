package main

import (
	"errors"
	"net"
	"os"
	"syscall"
	"testing"
)

func opErr(err error) error {
	return &net.OpError{Op: "dial", Net: "tcp", Err: os.NewSyscallError("connect", err)}
}

type timeoutErr struct{}

func (timeoutErr) Error() string   { return "i/o timeout" }
func (timeoutErr) Timeout() bool   { return true }
func (timeoutErr) Temporary() bool { return true }

func TestClassify(t *testing.T) {
	for _, c := range []struct {
		name string
		err  error
		want string
	}{
		{"reached", nil, "reached"},
		{"dns", &net.DNSError{Err: "no such host", Name: "example.org"}, "dns-failed"},
		{"refused", opErr(syscall.ECONNREFUSED), "refused"},
		{"host unreachable", opErr(syscall.EHOSTUNREACH), "no-route"},
		{"network unreachable", opErr(syscall.ENETUNREACH), "no-route"},
		{"invalid argument is not a block", opErr(syscall.EINVAL), "error(dial tcp: connect: invalid argument)"},
		{"timeout", &net.OpError{Op: "dial", Net: "tcp", Err: timeoutErr{}}, "timeout"},
		{"other", opErr(syscall.EACCES), "error(dial tcp: connect: permission denied)"},
		{"plain", errors.New("boom"), "error(boom)"},
		{"first line only", errors.New("boom\nmore"), "error(boom)"},
	} {
		if got := classify(c.err); got != c.want {
			t.Errorf("%s: got %q, want %q", c.name, got, c.want)
		}
	}
}
