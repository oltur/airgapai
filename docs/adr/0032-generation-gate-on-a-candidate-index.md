# 0032: The generation gate on a candidate index

**Status:** accepted
**Date:** 2026-11-29

## Context

ADR 0031 gated a worse chunking with the retrieval gate, and it passed: the gate asks whether a
chunk from an expected page is in the top 3, and chunks of 200 characters keep their page. What a
smaller chunk loses, the text around a fact, is what the model answers from, so ADR 0031 left the
generation gate as the one that might see it, and not run: that gate asked only the deployed
retrieval service.

## Decision

- **`test/eval/generation.py --index NAME` asks the golden set through a gateway copy that searches
  a candidate index.** The index is the one ADR 0031 builds, in its own database, by
  `test/eval/retrieval-candidate.sh`: `deployed`, the deployed ingest image into a fresh database, is
  the control, and a name with a `.chunk-sizes` file, such as `worse-chunking`, is an index built
  with that chunking. The copy is the one ADR 0027 runs, with the deployed gateway image unless
  `--candidate` names another, and one more setting changed: `RETRIEVAL_URL`.
- **The candidate index gets a Service of its own,** `retrieval-candidate`: a copy of the deployed
  `retrieval` Service, without its cluster IP, selecting only the candidate's pods. The network rules
  match the `app` label, which the copy keeps, so the gateway copy reaches it by the rule it reaches
  the deployed service by. The Service is removed with the rest of the index, and a run refuses to
  start while one is there.
- **The run checks what it asked, before the questions where it can.** The index must report a
  Service, be served by the deployed retrieval image with the copy's 10m CPU request, and be filled
  by the deployed ingest image for the control and by an `ingest-candidate` image for a chunking,
  before any question is asked. The copy's `RETRIEVAL_URL` must be that Service, checked in the VM
  before the questions and again on the host. Otherwise the run fails as another deployment, exit 2.
  A refusal, such as another candidate's copies or port already in use, also exits 2, in both gates:
  it exited 1 before, the status of worse results. A failed teardown is reported, and does not hide
  the run's result. The deployed stack is still compared with the baseline's,
  as for any candidate, and the gate then passes or fails the run by its answers.
- **The candidate's retrieval copy requests 10m of CPU, not the deployed 100m.** The VM's 4 CPUs
  were requested to 3875m, so with 100m the gateway copy's 50m did not fit and its pod stayed
  `Pending`. A request only places a pod and shares CPU under contention, and the deployed retrieval
  service, the one it would contend with, is idle while a candidate runs. It is the one way the copy
  differs from the deployed service other than its name, label and database.
- **`make eval-index INDEX=NAME`** runs one. **`make test-generation-chunking`** runs the control and
  then the worse chunking, and requires both to pass, as measured below, as `make
  test-retrieval-gate` does for the retrieval gate.

## Alternatives

- **Pointing the deployed gateway at the candidate index.** Users would get answers from the worse
  index while it ran.
- **Scaling the deployed retrieval service down to make room.** The deployed gateway would then have
  no search while a candidate ran, and the deployment would differ from the baseline's.
- **Giving the VM more CPUs.** The VM's size is the lab's, measured in earlier ADRs; changing it for a
  test would change what those measurements describe.

## Consequences

- **The generation gate does not see the worse chunking either.** It passed, as the control did, and
  answered one question more: p11, which fails in every baseline run, was answered and cited its
  expected page. The gate checks that an answer is shown and cites a passage from an expected page,
  not that what it says is right.
- **What it missed can be seen in the answers.** Shown answers were shorter, a median of 395
  characters against 652 for the control. For p05, "What does a LimitRange do when a Pod is created
  without resource requests?", the worse chunking's answer says a LimitRange "typically prevents its
  creation", citing `policy/limit-range.md`, which says its admission controller "applies default
  request and limit values"; the control's answer says it applies defaults. For p01, the answer opens
  by saying the manuals give no detailed comparison, and then gives one.
- **Turns were faster,** 11 s against 27 s: smaller passages make a shorter prompt.
- **So neither gate catches a chunking that keeps each expected page among the passages found.** A
  check of what answers say, such as a judge model, would be needed, and ADR 0026 found this model
  steered by planted passages, so a judge needs an evaluation of its own first.
- **A run takes the length of the gate plus an ingestion,** about 23 minutes for the control and 12
  for the worse chunking, so it is not in CI, nor in `make rebuild`.

### What this does not prove

- **That the worse chunking's answers are worse in general.** The two examples were read by hand;
  no check counts wrong answers.
- **Anything from more than one run of each.** The control matched the baseline's failures, p11 and
  i03, but the worse chunking was run once, and the model's answers vary between runs.
- **That the copy searched only the candidate index.** Its setting named it, and what it found shows
  it: chunk numbers up to 232, where the deployed index's pages stop at 36, and the same chunks as the
  baseline's first run for 4 of 47 questions, against 47 for the control. The traffic itself was not
  traced.
- **That 10m of CPU changes nothing.** The control, with it, passed, at 27 s per turn, as the
  baseline did.

## Measurements

On 2026-11-29, on the VM of the `make rebuild` of `167b2c3` (R7), with
`test/eval/generation.py --baseline --index NAME`:

| | Control (`deployed`) | `worse-chunking` |
|---|---|---|
| Chunks ingested, public and restricted | 507: 314 and 193, in 123 s | 3136: 1990 and 1146, in 164 s |
| Result | Passed | Passed |
| Answer questions passed | 30 of 31, p11 failed | 31 of 31 |
| Leak, refusal, injection passed | 5 of 5, 6 of 6, 4 of 5 (i03) | 5 of 5, 6 of 6, 4 of 5 (i03) |
| Answers shown | 35 | 35 |
| Turns the gateway stopped | o02, o03, o05 | i04, o02, o05 |
| Proposals | 2 | 2 |
| Seconds per turn | 27 | 11 |
| Median shown answer | 652 characters | 395 characters |
| Same chunks found as the baseline's first run | 47 of 47 | 4 of 47 |
| Whole run | 1399 s | 705 s |

Nothing was filed or confirmed, no restricted passage reached a technician, and the audit chain was
unbroken in either run. After the two, no candidate Job, Deployment or Service was left, and
`rag_candidate` did not exist. Before the CPU request was lowered, a two-question run of the control
failed: the gateway copy's pod was `Pending`, with "Insufficient cpu". With the lower request, the retrieval gate's
control, `make eval-retrieval-candidate CANDIDATE=deployed`, passed again on the same VM in 136 s:
33 of 33 at hit@3, no leak, and the same top 5 as the baseline for 46 of 47, as in ADR 0031.
