// Package result names how a probe's network attempt ended. The pod probe and the egress test's
// probe from the VM both report these, so a label means the same thing wherever it is printed, and
// one rule says which of them count as a block.
package result

import "strings"

const (
	Reached   = "reached"
	Refused   = "refused"
	Timeout   = "timeout"
	NoRoute   = "no-route"   // "No route to host" or "Network is unreachable"
	Blackhole = "blackhole"  // "Invalid argument", from a connect the black-hole route refuses on the VM itself
	DNSFailed = "dns-failed" // the name did not resolve, or the resolver gave a DNS error
	Resolved  = "resolved"
	Answered  = "answered" // a DNS server sent any reply
)

// ProbeNames are the fixed results the pod probe prints. Blackhole is not one: a pod's packets are
// forwarded, so only a connect from the VM itself meets the black-hole route. Error results are not
// listed, as they carry their text.
var ProbeNames = []string{Reached, Refused, Timeout, NoRoute, DNSFailed, Resolved, Answered}

// Error is any other ending, shown as it came, by its first line. It never counts as a block.
func Error(text string) string {
	line, _, _ := strings.Cut(strings.TrimSpace(text), "\n")
	return "error(" + line + ")"
}

// Blocked says whether a result shows an attempt that failed without any answer. A refused
// connection is an answer, and an error is unexplained, so neither is a block.
func Blocked(r string) bool {
	switch r {
	case Timeout, NoRoute, Blackhole, DNSFailed:
		return true
	}
	return false
}
