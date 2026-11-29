# 0008: Egress test and layer matrix

**Status:** accepted
**Date:** 2026-11-01

## Context

Phase 1 is done when `make rebuild` passes from the bundle, the layer matrix matches, and every control
behaves as expected. A blocked connection proves little alone: it would also be blocked by a broken
test or a dead listener. So each block needs a case where the same attempt succeeds.

## Decision

- **The test runs on the host, in Go** (`test/egress`), because it must change the host firewall and
  the VM's routes from outside the cluster.
- **The canary sits on temporary host addresses:** a dummy interface holding `198.51.100.1` (a
  documentation range) and the metadata address. "VM path open" means a firewall rule and a VM route to
  those addresses only. No step opens a path to the internet.
- **Everything opened is closed** on exit, on a signal and at the start of the next run, and the test
  ends by checking the firewall, routes and default deny. It refuses to start if the host firewall table
  is missing or differs from the repository.
- **Pods have no standing path to Zot.** Containerd pulls from the node, and no workload needs the
  registry. The plan's positive control uses an allow rule created during the test for one namespace,
  then removed, so it adds no permanent hole.
- **Host listeners are discovered with `ss`,** so a new host service is covered without editing the test.

## Consequences

`make rebuild` passed: 185 checks across the four test suites, of which `test-egress` is the last.
A rerun of `test-egress` on the previous build also passed.

| | Policy on | Policy off |
|---|---|---|
| **VM path closed** | Blocked | Blocked |
| **VM path open** | Blocked | **Reached**, and logged by the canary |

The cells hold for TCP to the canary, TCP to the metadata address and a direct DNS query. Other results:

| Check | Result |
|---|---|
| `egress-new` and `workloads` to public IPs, public IPv6, HTTPS by name, external DNS | Blocked |
| The same pods to gateway, metadata, host listeners, node and API service | Blocked |
| Online host to the same public IPv4 targets, before and after (control) | Reached |
| Cluster DNS (positive control) | Resolves |
| API, kubelet and API service with the policy off (control) | Reached |
| VM and `kube-system` pod to public IP, path closed | Blocked |
| VM and `kube-system` pod to the canary, path open (control) | Reached |
| `forgejo`, `argocd`, `kyverno`, `zot` pods to the canary, path open, policy on | Blocked |
| Host listener on the bridge, from pod and VM, firewall in place | Blocked |
| The same listener, firewall opened (control) | Reached |
| Random DNS label through cluster DNS, path open, no forwarder | Zero logged |
| The same with a forwarder added to CoreDNS (control) | Logged |
| The same with the forwarder and the path closed | Zero logged |
| `hostNetwork` pod; unsigned image; signed pod as control | Rejected; rejected; admitted |
| Pod to Zot: no rule; rule for its namespace; other namespace; rule removed | Blocked; reached; blocked; blocked |
| Registry down: running pod; container restart from cache; new unsigned pod | Continues; works; denied |
| Host firewall boot service, after a real host reboot with the VM off | Loaded the table unaided |

Controls found two faults that a block alone would have hidden:

| Finding | Consequence |
|---|---|
| The forwarder control logged nothing: the Corefile says `cache  30` with two spaces, so the test's edit did nothing | The edit matches any spacing, and the test stops if no forwarder was added |
| `signed-images.sh` accepted the `Running` phase, and its pod's `sleep` argument made the probe exit: a crash-looping pod would have passed | The pod now serves, and the check requires it to be ready |

On 2026-11-27, in the `make rebuild` of `8416b05`, the registry-back control failed once: it
connected from the VM a single time, straight after Zot's rollout was ready, and got an answer it did
not recognise, which it reported as `no-route`. The next check, a signed pod admitted within 60 s,
passed, and so did the whole test when run again on that VM. What the failed attempt got is not
known, as the label hid it, so a slow service update is the likely cause, not a shown one. The VM's
controls, the registry down and back, the firewall opened and the canary path open, now try every 3 s
and start no new attempt after 45 s, as the pod probes do. The same fault labelled every answer the
VM's probe did not recognise as `no-route`, a block: once it showed what came, the four VM checks to a
public IP and the closed canary gave `connect: Invalid argument`, which is how the black-hole route of
ADR 0004 answers. They are now reported as `blackhole`. `timeout`, `refused`, "No route to host" and
"Network is unreachable" keep their labels, and any other answer is shown as it came and counts as a
failure, not a block. "Invalid argument" is not only the black-hole route's answer, but the test's
addresses are fixed, and one that does not parse is now reported as such. The test passed after the
change, on the same VM, with each of those four blocked by the black-hole route, and again in the
`make rebuild` of `cc7de5f` on 2026-11-29, which passed.

The pod probe in `test/probe` made the same merge: it called "Invalid argument" `no-route` too, and
reported any error it did not name as a bare `error`. A pod's packets are forwarded through the node,
and a black-hole route drops those without an answer, so a pod should time out, not get "Invalid
argument"; one that does has another cause, and should not count as a block. So the pod probe keeps
`no-route` for "No route to host" and "Network is unreachable" only, and shows anything else,
"Invalid argument" included, as `error(...)` with the error's first line, which no check counts as a
block. A name lookup that fails without a DNS error is now classified the same way, not as
`dns-failed`. Unit tests cover each result `classify` gives; the lookup and DNS query paths have none.
In R5, three pod checks to public IPv6 gave `no-route`, and so did the gateway, in an `info` line the
test does not check, but the probe did not say which error each got. In the `make rebuild` of
`0b4cf7b` on 2026-11-29, with the change, which passed, all four were still `no-route`, so each was
"No route to host" or "Network is unreachable", not "Invalid argument". No pod result was
`error(...)`.

The labels were written out separately in the pod probe, in the egress test and in its rule for a
block, which is how #38 fixed one probe and left the other. They now live in one Go package,
`test/probe/result`, which both use, with one `Blocked` rule: `timeout`, `no-route`, `blackhole` and
`dns-failed` are blocks, and `refused` and any `error(...)` are not. The VM's probe shows an unnamed
answer as `error(...)` too, where it printed `other(...)`, and gives `blackhole` only for an IPv4
connect: over IPv6, link-local above all, "Invalid argument" has other causes, such as a bad scope.
Its two IPv6 checks, which counted anything but a connection as blocked and printed no label, now
go through the same connect: on the R6 VM on 2026-11-29, `make test-egress` passed with the change,
the VM to public IPv6 giving `no-route`. Two cases are stricter and have not been seen: the
link-local check did not run, as the host bridge had no link-local address, and a VM with IPv6
disabled would get "Address family not supported", an error, which now fails the check where it
passed before. The shell tests cannot import the package; a unit test checks that each result they
expect from the probe is one the pod probe prints, and that every probe call outside an info line
is in the form it checks. The probe's `lookup` and DNS query paths still have no unit test. The
`make rebuild` of `167b2c3` on 2026-11-29 (R7), which built the probe image with the shared names,
passed. Each pod check gave the label it gave in R6, the VM to public IPv6 gave `no-route` where R6
printed no label, and the link-local check was again not applicable, so its stricter reading has
still not run.

What this does not prove:

- **The canary is on the host, not on a remote network.** The test shows the path to one address opens
  and closes. It relies on the host forward chain and on the VM's black-hole route for everything else.
  Public targets are blocked, but no open-path control exists for them, by design.
- **The gateway has no open-path control.** It gave `no-route` with the policy off, so its block is not
  shown to come from the policy.
- **IPv6 has no open-path control.** The VM has link-local IPv6 only, and no global address. Pods and the
  VM failed to reach a public IPv6 address. The host bridge had no link-local address, so that check was
  not applicable and is reported as such. The host's own IPv6 connectivity was not tested as a control.
- **Forgejo, Argo CD, Kyverno and Zot were tested with an added probe pod,** not their own pods. The
  labels of the real pods would make their Deployments and Services adopt the probe. Argo's and Kyverno's
  rules apply to the whole namespace. Forgejo's runner and server rules were read, not exercised.
- **Other protocols, such as ICMP, were not tested.** The matrix covers TCP and DNS over UDP.
- **Host listeners are read at test time,** from the listening sockets of that moment.

Known limits:

- **A registry outage stops new pods, signed ones too.** The verifier needs the registry to check a
  signature, so a pod rescheduled during an outage would not start. This fails closed, and it is an
  availability cost.
- **Not closed by this test:** plain HTTP to Zot and Forgejo, policies outside Argo CD with no alert on
  removal, Secrets at rest, no kube-bench scan, and the limits listed in ADRs 0006 and 0007.
- **The bundle build is online,** by design. Only the VM's install and everything after it are offline.

## Measurements

Measured on 2026-11-01 on the NUC, in a VM limited to 8 GiB and 4 vCPUs, from one `make rebuild` with
downloads cached. The memory and disk figures were read straight after its tests.

| What | Value |
|---|---|
| Destroy, bundle and VM up | 225 s |
| All four test suites | 572 s |
| Bundle ISO | 1321 MiB |
| VM disk file | 6.8 GiB |
| Guest memory in use, excluding cache | 3296 MiB |
| `/var/lib/rancher/rke2` | 5.6 GiB |
| `/var/lib/airgapai/registry` | 431 MiB |
| `/var/lib/airgapai/forgejo` | 11 MiB |
