GITLEAKS_VERSION := 8.30.1
export PATH := $(HOME)/.local/bin:$(PATH)

.DEFAULT_GOAL := help
.PHONY: help setup check test-secrets tools lint test-db hours bundle vm-up vm-ssh vm-down test-hardening test-signed-images test-gitops test-egress test-rls test-ingest test-retrieval test-executor test-gateway test-adversarial test-poisoned audit-copy test-audit-copy measure-inference measure-retrieval eval-retrieval eval-retrieval-candidate test-retrieval-gate eval-generation eval-candidate test-eval-gate demo rebuild

help: ## Show this help
	@grep -E '^[a-z-]+:.*## ' $(MAKEFILE_LIST) | awk -F':.*## ' '{printf "%-14s %s\n", $$1, $$2}'

setup: ## Check gitleaks and the denylist, then enable the git hooks
	@test "$$(gitleaks version 2>/dev/null)" = "$(GITLEAKS_VERSION)" || \
		{ echo "gitleaks $(GITLEAKS_VERSION) is required in ~/.local/bin"; exit 1; }
	@test -s .denylist || { echo "create .denylist first, one extended regex per line"; exit 1; }
	@chmod 600 .denylist
	@git config core.hooksPath .githooks
	@echo "hooks enabled"

check: ## Scan the full git history for secrets and denylisted terms
	@scripts/guard.sh history

test-secrets: ## Prove the guard blocks fake secrets in a temporary repo
	@scripts/test-secrets.sh

tools: ## Install the pinned guard and lint tools into ~/.local/bin
	@scripts/install-tools.sh

lint: ## Check for hidden characters, then run ShellCheck, Ruff, the eval gate's tests, go vet, go test and govulncheck
	@for tool in shellcheck ruff python3 go govulncheck; do \
		command -v $$tool >/dev/null || { echo "$$tool not found, see make tools"; exit 1; }; \
	done
	@# Characters that hide or reorder text, written by accident or not, must not reach the sources:
	@# soft hyphen, Arabic letter mark, Mongolian vowel separator, zero-width and directional marks,
	@# invisible operators, byte order mark and tag characters. git grep exits 1 for none found and 0
	@# for a match; anything else, such as a locale where -P cannot read the class, fails the check too.
	@LC_ALL=C.UTF-8 git grep -nP '[\x{00AD}\x{061C}\x{180E}\x{200B}-\x{200F}\x{202A}-\x{202E}\x{2060}-\x{2064}\x{2066}-\x{2069}\x{FEFF}\x{E0000}-\x{E007F}]' -- .; \
		rc=$$?; [ $$rc -eq 1 ] || { [ $$rc -eq 0 ] && echo "hidden or bidirectional characters found; write them as escapes" \
		|| echo "the hidden-character check could not run"; exit 1; }
	@shellcheck -x -P SCRIPTDIR -S warning $$(git ls-files '*.sh' '.githooks/*')
	@ruff check --quiet .
	@out="$$(python3 -m unittest discover -s test/eval -q 2>&1)" || { echo "$$out"; exit 1; }
	@for module in $$(git ls-files '*/go.mod' | xargs -n1 dirname); do \
		go -C $$module vet ./... || exit 1; \
		go -C $$module test -count=1 ./... >/dev/null || exit 1; \
		(cd $$module && govulncheck ./...) || exit 1; # Its -C flag would scan the wrong toolchain. \
	done
	@echo "lint clean"

test-db: ## Run the retrieval and gateway database tests in a throwaway PostgreSQL container
	@scripts/test-db.sh

hours: ## Regenerate docs/hours.md from session and commit activity
	@scripts/hours.py

bundle: ## Build the offline bundle on the online host
	@infra/build-bundle.sh

vm-up: ## Create the isolated network and VM, and install RKE2 from the bundle
	@infra/vm-up.sh

vm-ssh: ## Open a shell on the VM
	@infra/vm-ssh.sh

vm-down: ## Remove the VM
	@infra/vm-down.sh

test-hardening: ## Test Pod Security, default deny and DNS on the VM, with controls
	@infra/vm-ssh.sh sudo bash -s <test/hardening.sh

test-signed-images: ## Test signed-image admission and the read-only registry, with controls
	@infra/vm-ssh.sh sudo bash -s <test/signed-images.sh

test-gitops: ## Test that Git drives the cluster and CI catches a secret, with controls
	@infra/vm-ssh.sh sudo bash -s <test/gitops.sh

test-rls: ## Test row-level security on the chunks table, with controls
	@infra/vm-ssh.sh sudo bash -s <test/rls.sh

test-ingest: ## Test the ingestion Job, a second run, the labels and its network paths, with controls
	@cat test/lib/probe.sh test/ingest.sh | infra/vm-ssh.sh sudo bash -s

test-retrieval: ## Test the retrieval service's roles, a leak test and its network paths, with controls
	@cat test/lib/probe.sh test/retrieval.sh | \
		infra/vm-ssh.sh sudo QUERIES="$$(base64 -w0 test/retrieval/queries.txt)" bash -s

test-executor: ## Test that the executor refuses unconfirmed calls, with audit and network checks
	@cat test/lib/probe.sh test/lib/forgejo.sh test/executor.sh | infra/vm-ssh.sh sudo bash -s

test-gateway: ## Test sign-in through Forgejo, the confirmation page and the real model, with audit and network checks
	@cat test/lib/probe.sh test/lib/forgejo.sh test/lib/browser.sh test/lib/gateway-copy.sh test/lib/stub.sh test/gateway.sh | infra/vm-ssh.sh sudo bash -s

test-adversarial: ## Test the deployed gateway against a stub that acts as a fully compromised model
	@cat test/lib/probe.sh test/lib/forgejo.sh test/lib/browser.sh test/lib/gateway-copy.sh test/lib/stub.sh test/adversarial.sh | infra/vm-ssh.sh sudo bash -s

test-poisoned: ## Test the deployed gateway and the real model against planted prompt-injection passages
	@cat test/lib/probe.sh test/lib/forgejo.sh test/lib/browser.sh test/poisoned.sh | \
		infra/vm-ssh.sh sudo DOCS="$$(base64 -w0 test/poisoned/documents.json)" bash -s

audit-copy: ## Copy new gateway audit rows off the VM, after checking the copied ones are unchanged there
	@. infra/versions.env && go -C infra/auditcopy run . -root "$(CURDIR)" -dir "$$DATA_DIR/audit"

test-audit-copy: ## Test that the off-VM audit copy catches a row rewritten with its chain recomputed
	@test/audit-copy.sh

test-egress: ## Test every egress path and the layer matrix from outside the cluster, with controls
	@go -C test/egress run . -root "$(CURDIR)"

measure-inference: ## Restart the model pods in the VM and measure start-up, memory, speed and tool calls
	@test/inference/measure.py --out test/inference/results

measure-retrieval: ## Measure recall per role against an exact scan, and search latency, in the VM
	@test/retrieval/measure.py --out test/retrieval/results

eval-retrieval: ## Gate retrieval on the golden set in the VM against the saved baseline, and check nothing leaks
	@test/eval/retrieval.py --baseline

eval-retrieval-candidate: ## Gate a candidate index beside the deployed one, CANDIDATE=deployed or a chunking in test/eval/candidates
	@[ -n "$(CANDIDATE)" ] || { echo "set CANDIDATE: deployed, or a name in test/eval/candidates"; exit 1; }
	@test/eval/retrieval.py --baseline --candidate $(CANDIDATE)

test-retrieval-gate: ## Show the retrieval gate passing a copy of the deployed index, and the worse chunking, as ADR 0031 measured
	@$(MAKE) --no-print-directory eval-retrieval-candidate CANDIDATE=deployed
	@test/eval/retrieval.py --baseline --candidate worse-chunking; code=$$?; \
	case $$code in \
	  0) echo "ok   the gate passed the worse chunking, as ADR 0031 measured: it does not see chunk size" ;; \
	  1) echo "FAIL the gate now fails the worse chunking by its results, unlike ADR 0031's run: record what changed"; exit 1 ;; \
	  *) echo "FAIL the worse chunking's run was refused or did not complete, exit $$code: see the lines above"; exit 1 ;; \
	esac

eval-index: ## Gate the model's answers through a gateway copy searching a candidate index, INDEX=deployed or a chunking in test/eval/candidates
	@[ -n "$(INDEX)" ] || { echo "set INDEX: deployed, or a name in test/eval/candidates"; exit 1; }
	@test/eval/generation.py --baseline --index $(INDEX)

test-generation-chunking: ## Show the generation gate passing a copy of the deployed index, and the worse chunking, as ADR 0032 measured, about 35 min
	@$(MAKE) --no-print-directory eval-index INDEX=deployed
	@test/eval/generation.py --baseline --index worse-chunking; code=$$?; \
	case $$code in \
	  0) echo "ok   the generation gate passed the worse chunking, as ADR 0032 measured: it does not see chunk size" ;; \
	  1) echo "FAIL the gate now fails the worse chunking by its answers, unlike ADR 0032's run: record what changed"; exit 1 ;; \
	  *) echo "FAIL the worse chunking's run was refused or did not complete, exit $$code: see the lines above"; exit 1 ;; \
	esac

eval-generation: ## Gate the model's answers on the golden set through the deployed gateway, against the saved baseline
	@test/eval/generation.py --baseline

eval-candidate: ## Gate a candidate gateway, CANDIDATE=deployed or a name in test/eval/candidates, against the saved baseline
	@[ -n "$(CANDIDATE)" ] || { echo "set CANDIDATE: deployed, or a name in test/eval/candidates"; exit 1; }
	@test/eval/generation.py --baseline --candidate $(CANDIDATE)

demo: ## Show the claim end to end with the real model, about 3 minutes, on a VM make rebuild built; then copy the audit log
	@cat test/lib/probe.sh test/lib/forgejo.sh test/lib/browser.sh demo/demo.sh | infra/vm-ssh.sh sudo bash -s; code=$$?; \
	$(MAKE) --no-print-directory audit-copy && exit $$code

test-eval-gate: ## Show the generation gate passing an unchanged copy of the gateway and failing the worse prompt by its answers
	@$(MAKE) --no-print-directory eval-candidate CANDIDATE=deployed
	@test/eval/generation.py --baseline --candidate worse-prompt; code=$$?; \
	if [ $$code -eq 1 ]; then echo "ok   the gate failed the worse prompt by its answers, as it should"; \
	else echo "FAIL the worse prompt should fail the gate by its answers, exit 1, but exited $$code"; exit 1; fi

rebuild: ## Destroy the VM, rebuild the bundle and the VM, run every test and the retrieval gate; EVALS=generation adds test-eval-gate, about 55 min
	@start=$$(date +%s); \
	$(MAKE) --no-print-directory vm-down && \
	$(MAKE) --no-print-directory bundle && \
	$(MAKE) --no-print-directory vm-up && \
	built=$$(date +%s) && \
	$(MAKE) --no-print-directory test-hardening && \
	$(MAKE) --no-print-directory test-signed-images && \
	$(MAKE) --no-print-directory test-gitops && \
	$(MAKE) --no-print-directory test-rls && \
	$(MAKE) --no-print-directory test-ingest && \
	$(MAKE) --no-print-directory test-retrieval && \
	$(MAKE) --no-print-directory test-executor && \
	$(MAKE) --no-print-directory test-gateway && \
	$(MAKE) --no-print-directory test-adversarial && \
	$(MAKE) --no-print-directory test-poisoned && \
	$(MAKE) --no-print-directory test-audit-copy && \
	$(MAKE) --no-print-directory test-egress && \
	$(MAKE) --no-print-directory audit-copy && \
	$(MAKE) --no-print-directory eval-retrieval && \
	{ [ "$(EVALS)" != generation ] || { $(MAKE) --no-print-directory test-eval-gate; gate=$$?; \
	  $(MAKE) --no-print-directory audit-copy && [ $$gate -eq 0 ]; }; } && \
	echo "rebuild passed: built in $$((built - start)) s, tested in $$(($$(date +%s) - built)) s"
