.PHONY: tools-install test-domain test-platform test-tools test-adapters test-cmd gate-coverage binary-check dev-token generate generate-client tidy test vet-integration up down lint fmt-check lint-web test-web test-web-ci \
        build-web build-images prototype prototype-down security security-go security-npm loadtest ci ci-checks ci-integration tools-check docs-index-check docs-doctest lock-check

# Pinned versions of the `go install`ed build tools. `include`, not a copy:
# CI calls `make tools-install`, so this one file is what both a runner and
# a developer's machine install from. A missing file is a hard error here,
# deliberately — a silently-empty version variable would install `@`.
include tools/versions.env

# Dependency-free domain + app tests only — no DB, no generated code needed.
# This is the T0 resume gate (HANDOFF.md): if this isn't green, nothing else matters.
test-domain:
	go test ./internal/.../domain/... ./internal/.../app/... -race -count=1

# The cross-cutting platform packages — the auth spine above all. Until T13.4
# these ran in NO gate at all (#138): test-domain's pattern is
# `./internal/.../domain/... ./internal/.../app/...`, which matches nothing
# under internal/platform/, and no other `ci` step reached them either. The
# single most security-critical package in the repo was the least verified.
#
# Deliberately a SEPARATE target rather than widening test-domain's glob:
# test-domain is defined (above, and in HANDOFF.md) as the product's pure
# domain+app resume gate, and internal/platform is neither domain nor app.
# test-tools already set the precedent for "real tests that aren't the pure
# core get their own target".
#
# One flat pattern covers all five packages with NO exclusions, which was
# checked rather than assumed — `go list -deps ./internal/platform/...`
# resolves nothing under internal/gen, so this needs no codegen, and
# internal/platform/pg only builds a pgxpool config (it opens no connection
# at test time, and ships no test files), so it needs no database. That makes
# this the same Docker-free, codegen-free gate class as test-domain, which is
# why it can sit next to it in `ci` rather than behind `generate`.
#   auth, auth/rs256, grpcrecovery  - real tests (stdlib + grpc + jwt only)
#   idgen, pg                       - no test files; compiled, not run
test-platform:
	go test ./internal/platform/... -race -count=1

# Build/CI tooling that carries real logic and therefore real tests
# (currently the vulngate security gate). Not part of test-domain, which is
# deliberately scoped to the product's pure core.
test-tools:
	go test ./tools/... -race -count=1

# The adapter ring: every internal/<context>/adapter/<x> package. Until T14.1
# these 22 packages ran in NO gate (#157) — including the five behavioural
# tests T13.1 wrote precisely because #146 had shipped without them, and the
# 216-line regression test PR #151 added to prove #146 stays fixed. Tests that
# no gate runs cannot fail a build, which is the failure mode one level out
# from "no tests at all".
#
# Depends on `generate` because SOME of these import the gitignored
# internal/gen (every adapter/postgres and adapter/grpcapi). The other 11 are
# codegen-free and could in principle sit in a codegen-free gate — but
# splitting them would take a hand-maintained list of which is which, and a
# hand-maintained list going stale inside one sprint is the exact defect
# T14.1 exists to remove (#157's own list missed
# internal/facilities/adapter/identity, created by its sprint sibling T13.3).
# One glob, no exclusions, no list.
#
# Docker-free: the testcontainers tests in these same packages sit behind
# //go:build integration and are not selected here. `make vet-integration`
# compiles those; `make ci-integration` runs them.
test-adapters: generate
	go test ./internal/.../adapter/... -race -count=1

# The composition root. cmd/server/main_test.go holds T13.5's three tests
# proving the server REFUSES to start without an auth verifier configured
# (#136) — a fail-closed property that is a property of this package's wiring
# and cannot be tested from internal/platform/auth. It ran in no gate either,
# and unlike the 22 it was missed by #157 and by the T14 plan's own
# enumeration too, both of which scanned `internal tools` and not `cmd`.
# Found by the check in this ticket rather than by another human re-reading
# the tree, which is the point of the check.
test-cmd: generate
	go test ./cmd/... -race -count=1

# The standing answer to "which packages hold tests that no gate executes?"
#
# Three consecutive sprints each closed that question for the packages named
# in one issue and left the next set open (T11 build tags -> T12
# internal/platform -> T13's 22 adapter packages; docs/process/t13-retro.md
# finding 2). Every fix was a glob written from a list, and every list was
# stale before its sprint ended. This target asks the GENERAL question
# instead, and both sides of it are computed at run time:
#
#   side A  every package holding a `func Test`, from a scan of the tree
#   side B  every package a `go test` reachable from `ci-checks` executes,
#           by parsing THIS Makefile and expanding its patterns with `go list`
#
# Side B being derived from the Makefile rather than copied into the tool is
# what stops the check from desynchronising when a target's pattern changes.
# There is no package list anywhere in the tool — that is the whole design
# constraint, and `go run` re-derives both sides on every invocation, so a
# package created by a future ticket is covered with no edit here.
#
# It exits non-zero AND names the offending packages: whoever trips this
# should not have to re-derive the analysis to act on it. Fix a failure by
# widening a `go test` pattern in a target reachable from `ci-checks` — never
# by adding an exclusion to the tool.
gate-coverage:
	go run ./cmd/gatecoverage

# The standing answer to "does HANDOFF.md's Docs index still describe the
# documents that exist?" Fails, naming each offender, when a sprint's document
# has no row, a Retro cell does not name the retro that exists, a row's cell
# count differs from the header's, a narrative keeps a stale "retro not yet
# written" claim without naming the file, or an ADR carries no status this
# project can classify.
#
# Added T62.1 after T62's Ceremony 1 — the first since T59 — found EIGHT
# sprints of accumulated debt: T54's Retro cell stale since T54, T58's row
# carrying four cells against a six-column header, T59's carrying eight, T60's
# and T61's missing entirely, and T42's narrative note stale for twenty
# sprints. Row correction is assigned to the next sprint's Ceremony 1, and six
# consecutive sprints held none. `docs/process/t60-retro.md` recommendation 4
# proposed a firmer prose rule; a rule six sprints did not follow will not be
# followed by the seventh for being written more firmly, so this is a gate.
#
# Both sides computed at run time — documents from a directory scan, claims
# from HANDOFF.md itself. **There is no phase list in the tool, and adding one
# is the one change that would defeat it**, exactly as gate-coverage says of
# its own. Every check asserts what a cell NAMES, never the absence of a
# phrase: a correction quotes the claim it retires, so a negative grep
# false-positives on the fix. Tool in tools/docsindex (covered by
# `make test-tools`), entry point cmd/docsindex.
docs-index-check:
	go run ./cmd/docsindex

# The standing answer to "does every documented command still print what the
# doc says it prints?" Fails, naming the file, the line, the command and both
# sides of the diff, when a figure pasted beside a command no longer
# reproduces.
#
# Added T67.5. sprint-process.md already requires that every quantity carry
# the command that produced it, and NOTHING enforced it. On the day this
# landed, CLAUDE.md's gate-coverage paragraph — which prints its own
# verification commands — asserted 27, 14 and "three" where the tree said 26,
# 13 and two. That file had been corrected line by line by three adversarial
# review passes 24 days earlier and drifted into three measurable falsehoods
# anyway, because nothing re-checked it.
#
# NOT "every numeral must carry a command": that is a presence check,
# satisfiable by pasting any command at all, and this project already has a
# documented case of a gate that `touch` could silence. This runs the command.
#
# Opt-in by a marker on the fence (```console doctest), because the author's
# intent is not recoverable from the command text — this repo holds two
# near-identical blocks, one claiming "prints nothing" and one offering a
# command so a reader can derive a figure the doc deliberately does not paste.
# A classifier cannot tell those apart and every version of one collapses into
# a command list or an exclusion list, which is the single change that would
# defeat this tool, exactly as gate-coverage says of its own package list.
#
# The blind spot that buys is printed on every run: unmarked prompt-bearing
# blocks are counted and located, never run. And a run that checked NO block
# FAILS, so "docs-doctest: OK" can never mean "I checked nothing".
#
# Docker-free and offline by construction: a block needing either must not be
# marked, and there is deliberately no Docker probe here (that would be the
# command classifier again). Tool in tools/docsdoctest (covered by
# `make test-tools`), entry point cmd/docsdoctest.
docs-doctest:
	go run ./cmd/docsdoctest

# The standing answer to "which hand-written lines cite a migration whose
# seeded data a later migration has since changed?"
#
# ADVISORY: it prints findings and ALWAYS EXITS 0. A failing gate here would
# assert a policy nobody decided -- that citing an older migration is wrong --
# and docs/process/t7-sprint-plan.md is the standing counter-example: it says
# the seeded courts "have no facility until backfilled", which is accurate AND
# anticipates 0034. Same citation shape as the two real defects, opposite truth
# value, and no static tool can tell them apart. Follows the report-never-fail
# decision recorded in tools/gatecoverage's Untested doc comment (#328 (b)).
#
# Narrow by construction: it flags a citation only when the cited migration
# SEEDED rows (INSERT) that a higher-numbered migration later MUTATED
# (UPDATE/DELETE). Schema drift -- a later ALTER -- is out of scope. That
# narrowing cut the report by roughly a factor of eight -- 363 findings across
# 141 files before it, measured at T68 -- while still catching both defects it
# was built from.
#
# The post-narrowing figure that stood here (45 across 34) is deliberately
# gone rather than corrected. It was accurate on F1's own branch and wrong
# three merges later, because F2 added files that cite migrations: the run now
# reports 49 across 33. A current count belongs in the run, not in a comment
# beside it. Rule 12, on the comment that documents the tool whose own doc
# comment made the same mistake.
#
# Tool in tools/stalecitations (covered by `make test-tools`), entry point
# cmd/stalecitations (covered by `make test-cmd`). Added T68.
stale-citations:
	go run ./cmd/stalecitations

# The standing answer to "which guards does this change ADD that no test
# would miss?" A guard whose deletion nothing notices is not a guard; it is a
# comment that happens to compile. 0007's waitlist reservation is the
# incident -- dropped by 0012, unnoticed for seventeen migrations.
#
# DELIBERATELY NOT IN ci-checks. Every mutant costs a package test run, so
# the cost scales with the change, not with the tree. Putting it in the gate
# would add minutes to every CI run for an advisory report. Run it on a
# branch before opening a PR, or wire it as its own CI job if that is wanted
# later.
#
# ADVISORY: reports and exits 0. A surviving mutant is evidence that nothing
# pins the guard -- not proof of a bug. Defensive checks the type system
# already prevents, and error branches no test can provoke, survive
# legitimately.
#
# IT MUTATES THE WORKING TREE, one file at a time, restoring each before the
# next. Run it on a clean tree. The restore is deferred and tested, but a
# killed process cannot run a defer, so `git status` is worth a glance after
# an interrupted run.
#
# Tool in tools/mutationpin (covered by `make test-tools`), entry point
# cmd/mutationpin (covered by `make test-cmd`). Added T68.
mutation-pin:
	go run ./cmd/mutationpin

# Mints a local-development bearer token against the committed dev key
# fixture in dev/auth/ (T14.9, issue #160), so an authenticated endpoint can
# actually be called locally:
#
#   TOKEN=$$(make -s dev-token)
#   curl -H "Authorization: Bearer $$TOKEN" localhost:8080/v1/recurring-hire-templates
#
# `@` and the banner-on-stderr split inside cmd/devtoken are what make that
# capture work: stdout carries the token and nothing else.
#
# This is NOT an auth bypass and does not weaken the deployed path. It signs
# with a keypair committed to this repository — public, therefore worthless —
# and cmd/server only ever trusts the JWKS its configuration names — the file
# AUTH_JWKS_FILE points at, or the endpoint AUTH_JWKS_URL fetches, which in a
# deployment is a real provider's (T15.7). `make up` mounts the fixture;
# nothing else does. See dev/auth/README.md.
dev-token:
	@go run ./cmd/devtoken

# buf (proto -> gRPC/gateway/OpenAPI) + sqlc (SQL -> typed Go) into internal/gen
# (gitignored, regenerate locally — see CLAUDE.md).
generate:
	buf generate
	sqlc generate

# The typed TypeScript client for the Vue app, from the same OpenAPI output.
# Runs `make generate` itself first (see web/scripts/generate-client.mjs), so
# this is the one command that brings ALL generated code up to date.
generate-client:
	@test -d web/node_modules || (echo "web/node_modules missing — running npm ci first"; npm --prefix web ci)
	npm --prefix web run generate:client

tidy:
	go mod tidy

# T64.4 — `web/package-lock.json` is load-bearing, and nothing noticed it going
# missing. It, not `package.json`, is what carries the resolved versions that
# fix an advisory (CLAUDE.md's npm gotcha: deleting an `overrides` entry changes
# nothing against an already-resolved tree), and a *fresh* resolve crashes on
# this dependency graph — so losing the file loses both the pins and the ability
# to re-derive them. T63.2 deleted it while investigating and recovered from a
# copy it happened to have taken, which is luck rather than process.
#
# This wires npm's OWN check rather than parsing semver ranges here, which is
# what the ticket asked for after testing it: `npm ci --dry-run --offline`
# reports both failures with precise diagnoses, needs no network (verified with
# an empty cache) and takes about 0.6s. A hand-written comparator would be a
# second implementation of semver in this repo.

# The MVP journey in a real browser. NOT part of ci-checks, and
# web/e2e/journey.mjs explains why: it needs a Postgres, a running server
# and a built client, which CI does not stand up. Run it by hand after
# touching the client, the gateway or either front door.
#
# It exists because 727 component tests against a fixture client could not
# see that the app had no way to reach its own backend (#339) or to create
# an account (#340). Both were found by opening a browser.
.PHONY: e2e
e2e:
	@command -v node >/dev/null || { echo "e2e: node is required"; exit 1; }
	@test -n "$(E2E_TOKEN_FILE)" || { \
	  echo "e2e: set E2E_TOKEN_FILE to a file holding a bearer token."; \
	  echo "     TOKEN=\$$(make -s dev-token) && echo \"\$$TOKEN\" > /tmp/t"; \
	  echo "     make e2e E2E_TOKEN_FILE=/tmp/t [E2E_APP_URL=http://127.0.0.1:5173]"; \
	  exit 1; }
	@mkdir -p build/e2e
	node web/e2e/journey.mjs "$(E2E_TOKEN_FILE)" build/e2e "$(or $(E2E_APP_URL),http://127.0.0.1:5173)"


# Run the prototype from the images the pipeline published, with no build,
# no codegen and no Go/Node toolchain — see compose.prototype.yml's header.
#
# This is the "let me see it run" path. `make up` is the development path and
# needs the full toolchain, because both Dockerfiles refuse to build without
# generated code; for 66 sprints that meant the only way to look at this
# product was to first get codegen working, and `make up` did not work
# either (#339, and the Go image that had never built).
#
# --no-build is load-bearing: docker-compose.yml defines `build:` for both
# services and the override only adds `image:`, so without it compose would
# happily build from this checkout and the published images would never be
# exercised. --pull always on the pull step keeps `edge` honest rather than
# serving a stale local copy of that tag.
PROTOTYPE_COMPOSE = -f docker-compose.yml -f compose.prototype.yml

.PHONY: prototype prototype-down
prototype:
	@docker info >/dev/null 2>&1 || { echo "No Docker daemon reachable — start it first (see 'make ci-integration' for the one-liner)."; exit 1; }
	docker compose $(PROTOTYPE_COMPOSE) pull
	docker compose $(PROTOTYPE_COMPOSE) up -d --no-build
	@echo
	@echo "prototype: up. The app is at http://localhost:5173"
	@echo "Sign in with a local-dev token:  TOKEN=$$(make -s dev-token)"
	@echo "Then /sign-in -> /welcome -> Discover > Add a facility -> Games > Create a game."
	@echo "See README's \"Your first run, in the browser\"."
	@echo "Stop with: make prototype-down"

prototype-down:
	docker compose $(PROTOTYPE_COMPOSE) down -v

# Builds both deployment images: the Go API server and the nginx-served web
# bundle. ONE definition of how this repo is containerised, used by a
# developer checking a Dockerfile change and by the CI pipeline alike — the
# workflow passes IMAGE_PREFIX/IMAGE_TAG and pushes what this target built,
# rather than carrying its own `docker build` lines. #129 recorded what the
# second copy costs: the Jenkinsfile re-listed `make ci`'s steps by hand and
# had already drifted by a whole check.
#
# Both Dockerfiles refuse to build without generated code (`internal/gen`
# and `web/src/api/generated`), on purpose — generating inside the image
# would mean reaching the BSR from the build sandbox. So this depends on
# both generate steps rather than letting the guard fire.
#
# Why this target has to exist at all: `make up` could not start this stack
# for 66 sprints because the API image had never built, and no gate built
# it. `make dockerfile-go-version` catches the specific defect that caused
# that; only an actual build catches the next one.
IMAGE_PREFIX ?= pickleball
IMAGE_TAG ?= dev

.PHONY: build-images
build-images: generate generate-client
	docker build -t $(IMAGE_PREFIX)/api:$(IMAGE_TAG) .
	docker build -t $(IMAGE_PREFIX)/web:$(IMAGE_TAG) web
	@echo
	@echo "build-images: OK — $(IMAGE_PREFIX)/api:$(IMAGE_TAG) and $(IMAGE_PREFIX)/web:$(IMAGE_TAG)"

# Fails when the Dockerfile's Go image tag does not match go.mod's `go`
# directive.
#
# They disagreed from the repository's first commit until 2026-10-17 —
# go.mod said 1.25.0, the Dockerfile said golang:1.24-bookworm — so
# `go mod download` failed inside the build and the API image never built.
# `make up` has therefore never worked, which is a large part of why this
# project reached 66 sprints without once running locally.
#
# No gate could see it because no gate builds the image: `ci-checks` runs
# tests and linters against the host toolchain, which is a different Go.
# Both sides are read at run time, so a go.mod bump cannot silently
# desynchronise this again.
.PHONY: dockerfile-go-version
dockerfile-go-version:
	@gomod=$$(awk '/^go /{print $$2; exit}' go.mod | cut -d. -f1,2); \
	image=$$(awk -F'[:-]' '/^FROM golang:/{print $$2; exit}' Dockerfile); \
	if [ -z "$$gomod" ] || [ -z "$$image" ]; then \
	  echo "dockerfile-go-version: could not read one of the versions (go.mod='$$gomod' Dockerfile='$$image')"; \
	  exit 1; \
	fi; \
	if [ "$$gomod" != "$$image" ]; then \
	  echo "dockerfile-go-version: FAIL — go.mod wants Go $$gomod, Dockerfile builds with golang:$$image."; \
	  echo ""; \
	  echo "  The image build will fail with:"; \
	  echo "    go: go.mod requires go >= $$gomod.0 (running go $$image.x; GOTOOLCHAIN=local)"; \
	  echo ""; \
	  echo "  Fix the FROM line in Dockerfile, or lower go.mod."; \
	  exit 1; \
	fi; \
	echo "dockerfile-go-version: OK — go.mod and Dockerfile both on Go $$gomod."

# Fails when a tracked file is a compiled ELF binary.
#
# Added T65.4's review pass, which found a 3 MB `docsindex` executable
# committed at the repository root by this very sprint. `go build ./cmd/<x>`
# with no -o drops the binary there, named after the package, and `git add
# -A` tracks it. Nothing noticed: it is not generated code, not a test, not
# a doc, and once TRACKED `git status` stays clean, so the next build lands
# a 3 MB diff in an unrelated commit.
#
# .gitignore now lists the five cmd/ names, and that list is exactly what
# this check exists not to depend on: it tests the PROPERTY (the ELF magic
# number, four bytes), so a sixth command, a renamed one, or a binary
# committed from anywhere else fails it too. Images, fonts and PDFs are
# binary and are not ELF, so there are no false positives to exempt — and
# an exemption list here would be the same mistake .gitignore's list
# already is.
binary-check:
	@bad=""; \
	for f in $$(git ls-files); do \
	  [ -f "$$f" ] || continue; \
	  magic=$$(head -c 4 "$$f" | od -An -tx1 | tr -d ' \n'); \
	  [ "$$magic" = "7f454c46" ] && bad="$$bad $$f"; \
	done; \
	if [ -n "$$bad" ]; then \
	  echo "binary-check: FAIL — tracked ELF executable(s):"; \
	  for f in $$bad; do echo "    $$f"; done; \
	  echo ""; \
	  echo "A compiled binary must not be committed. Remove it with"; \
	  echo "\`git rm --cached <file>\` and add it to .gitignore. If it came from"; \
	  echo "\`go build ./cmd/<x>\`, build to a scratch path instead:"; \
	  echo "    go build -o /tmp/<x> ./cmd/<x>"; \
	  exit 1; \
	fi; \
	echo "binary-check: OK — no tracked file carries the ELF magic number."

lock-check:
	@test -f web/package-lock.json || { \
	  echo "web/package-lock.json is MISSING."; \
	  echo ""; \
	  echo "Do not regenerate it with a fresh resolve: npm cannot resolve this graph"; \
	  echo "from scratch (CLAUDE.md's npm gotcha). Restore it from git:"; \
	  echo ""; \
	  echo "    git checkout HEAD -- web/package-lock.json"; \
	  echo ""; \
	  exit 1; }
	@command -v npm >/dev/null 2>&1 || { \
	  echo "lock-check CANNOT RUN: npm is not on PATH."; \
	  echo ""; \
	  echo "This is a missing tool, NOT a lockfile problem — the earlier version of this"; \
	  echo "target blamed the lockfile and told you to run npm, which also would not have"; \
	  echo "run. See 'make tools-check'."; \
	  exit 1; }
	@npm --prefix web ci --dry-run --offline >/dev/null 2>&1 || { \
	  echo "lock-check FAILED: npm cannot install web/ from the committed lockfile."; \
	  echo ""; \
	  d=$$(npm --prefix web ci --dry-run --offline 2>&1); \
	  echo "$$d" | grep -E "^npm error (Invalid|Missing|Added|Removed)|not in sync|can only install|npm-shrinkwrap" | head -12; \
	  echo "$$d" | grep -qE "^npm error (Invalid|Missing)|not in sync" || { \
	    echo "  (npm did not report a package.json/lockfile mismatch — so this is most"; \
	    echo "   likely a corrupt or unresolvable lockfile, or a dependency added to"; \
	    echo "   package.json without re-resolving. npm's raw first lines:)"; \
	    echo "$$d" | grep -E "^npm (error|warn)" | head -4; }; \
	  echo ""; \
	  echo "Fix with 'npm --prefix web install' (WITH the lockfile present), never by"; \
	  echo "deleting the lockfile."; \
	  exit 1; }
	@echo "lock-check: OK — web/package-lock.json is present, and npm can install from it."
	@echo "            (This does NOT prove the two files agree in both directions: npm ci"
	@echo "             tolerates a lockfile that is a strict superset of package.json. See"
	@echo "             docs/process/t64-retro.md §8.)"


# Full suite: everything, including packages that depend on generated code
# and the testcontainers-based concurrency integration test (T4), which
# needs Docker. Requires `make generate` to have been run first.
#
# -count=1 (T61) is NOT cosmetic consistency with the targets above: without
# it, Go serves this target's result from the build cache, so a second
# `make ci-integration` on an unchanged tree reports 2466 tests green in two
# seconds without starting a single container. That is precisely the wrong
# behaviour for the one target whose job is to execute non-deterministic
# concurrency tests — CLAUDE.md rule 10 asks for repeat runs, and a cached
# repeat is not a repeat. Found while doing those repeats.
test:
	mkdir -p build
	gotestsum --junitfile build/junit.xml -- -race -count=1 -tags=integration -coverprofile=build/coverage.out ./...

# Type-checks the //go:build integration files WITHOUT running them, so they
# stop being invisible to every gate a machine without Docker can run.
# `make test` and `make ci-integration` are the only other targets that compile
# these files, and both are hard-gated on a Docker daemon — so on a machine
# without one (which is most of them, and every agent session so far) a broken
# integration-tagged file reported green everywhere until a human happened to
# notice; booking's concurrency test broke twice in T11 for exactly this
# reason. See docs/process/t11-retro.md finding 2.
#
# This comment used to carry a count ("11 files across 4 contexts"). It was
# retired at T61 and stale again by T62, and it survived HERE after the sweep
# that fixed the documents — the second instance of that shape in two days
# (#322 was the first). Counts belong in a command, not in a comment:
#
#   for f in $(find . -name '*_test.go'); do \
#     head -5 "$f" | grep -q '^//go:build integration' && echo "$f"; done | wc -l
#
# Depends on `generate` deliberately: internal/gen/** is gitignored (see
# CLAUDE.md gotchas), so on a clean checkout the bare `go vet -tags=integration
# ./...` fails with "no required module provides package .../internal/gen/..."
# — a missing-codegen error that has nothing to do with build tags. Do NOT
# "fix" that by dropping -tags or narrowing the package pattern; the
# prerequisite is the fix. No Docker needed: vet compiles, it does not run.
vet-integration: generate
	go vet -tags=integration ./...

# `make up` now builds the web image too, which needs the generated TS
# client present on the host (see web/Dockerfile's guard).
up: generate-client
	docker compose up --build -d

down:
	docker compose down -v

lint:
	golangci-lint run ./...

# The formatting gate. Added T14.2; before it `make ci` had NO formatting
# check at all (`grep -n gofmt Makefile Jenkinsfile` returned nothing), so
# gofmt was enforced by review convention only. That is how two lines of
# struct-field alignment in internal/socialplay/domain/game.go survived nine
# PRs and three reviews which each independently re-observed them and
# correctly declined to fix an unrelated file inside their own scoped diff
# (#165). Every refusal was right; the outcome was still that nothing
# happened, because no gate owned the repository.
#
# This is ADDITIVE, not a duplicate of `lint`: .golangci.yml runs
# `default: none` plus errcheck/govet/ineffassign/staticcheck/unused and
# declares no `formatters` section, so `golangci-lint run ./...` reported
# "0 issues" on that exact unformatted file. Verified in T14.2's PR.
#
# `gofmt -l` prints the paths of files whose formatting differs from gofmt's
# and exits 0 either way, so the non-empty OUTPUT is the failure signal, not
# the exit code. A bare `gofmt -l ./...` as a recipe line would therefore
# pass silently on a mis-formatted tree — hence the capture-and-test below.
# Deliberately `-l` (list) and never `-w` (write): a gate that rewrites the
# agent's checked-out source reports green precisely by destroying the
# evidence it exists to surface, and leaves the workspace dirty.
#
# `set -e` matters: without it, a gofmt invocation that dies (e.g. a file
# with a syntax error) yields empty output and the gate would PASS on a tree
# it never actually checked.
#
# Scope is the Go tree: ./internal ./cmd ./tools. That INCLUDES the
# gitignored internal/gen, deliberately — which is also why this target sits
# AFTER `generate` in ci-checks rather than before it, so the set of files
# checked is identical on a clean checkout and a warm one instead of
# silently depending on whether codegen had been run. All 47 generated files
# are gofmt-clean today (buf's and sqlc's Go plugins format their output). If
# a future plugin ever emits unformatted code, CLAUDE.md rule 6 forbids
# hand-editing it and the fix is to narrow the path list here — not to drop
# the gate.
fmt-check:
	@set -e; \
	unformatted="$$(gofmt -l ./internal ./cmd ./tools)"; \
	if [ -n "$$unformatted" ]; then \
	  echo "fmt-check: FAIL — these files are not gofmt-formatted:"; \
	  for f in $$unformatted; do echo "    $$f"; done; \
	  echo; \
	  echo "Inspect with 'gofmt -d <file>', fix with 'gofmt -w <file>', then commit."; \
	  exit 1; \
	fi; \
	echo "fmt-check: OK — gofmt clean across ./internal ./cmd ./tools."

# The web equivalent of `make lint`. web/package.json has no eslint setup,
# so there is no `lint` script to call; `type-check` (vue-tsc) is the real
# static-analysis gate the web app has, and it catches genuine defects —
# it is what surfaced the T9.2 fixture drift SCRUM-6 fixed. Adding eslint
# is a reasonable follow-up but was out of scope for the CI ticket.
lint-web:
	npm --prefix web run type-check

test-web:
	npm --prefix web run test

# Same tests, plus a JUnit XML report for Jenkins to publish.
test-web-ci:
	mkdir -p build
	npm --prefix web run test:ci

build-web:
	npm --prefix web run build

# --- Security scanning ----------------------------------------------------
#
# Two scanners feed one gate (cmd/vulngate): new HIGH/CRITICAL findings fail
# the build, explicitly baselined ones do not. See security/vuln-baseline.json.

# govulncheck needs to reach the Go vulnerability database at vuln.go.dev.
# SKIP_GOVULNCHECK=1 is an escape hatch for an offline or egress-restricted
# machine. It is deliberately loud and deliberately NOT set in CI: a
# security scan that silently no-ops is worse than none, because it reports
# green while checking nothing.
security-go:
	mkdir -p build
ifeq ($(SKIP_GOVULNCHECK),1)
	@echo "*** WARNING: SKIPPING the Go vulnerability scan (SKIP_GOVULNCHECK=1). ***"
	@echo "*** No Go dependency was checked. Never set this in CI.              ***"
	@rm -f build/govulncheck.json
else
	go run golang.org/x/vuln/cmd/govulncheck@latest -format json ./... > build/govulncheck.json
endif

security-npm:
	mkdir -p build
	# npm audit exits non-zero when it FINDS vulnerabilities, which is not a
	# tool failure — vulngate decides what fails the build, so the report is
	# captured either way. `|| true` guards the exit code, not the output.
	cd web && npm audit --json > ../build/npm-audit.json || true

# The -go report is passed only if the Go scan actually produced one. This
# is a shell test, not make's $(wildcard), on purpose: make can evaluate (and
# cache) $(wildcard) before this rule's prerequisites have created the file.
security: security-go security-npm
	@if [ -f build/govulncheck.json ]; then \
	  go run ./cmd/vulngate -baseline security/vuln-baseline.json \
	    -go build/govulncheck.json -npm build/npm-audit.json; \
	else \
	  echo "NOTE: no Go scan report present — gating on npm findings ONLY."; \
	  go run ./cmd/vulngate -baseline security/vuln-baseline.json \
	    -npm build/npm-audit.json; \
	fi

# --- Load testing ---------------------------------------------------------
#
# Opt-in, never a per-PR gate — see loadtest/README.md. Needs a running
# stack (`make up`) and the k6 binary.
loadtest:
	@command -v k6 >/dev/null 2>&1 || { \
	  echo "k6 not found. Install it (https://k6.io/docs/get-started/installation/) then re-run."; \
	  exit 1; }
	k6 run loadtest/booking-quote.js

# --- CI parity ------------------------------------------------------------
#
# `make ci` runs exactly the checks the Jenkins pipeline's gating stages
# run, in the same order, so "works on my machine" and "green in CI" mean
# the same thing. As of T13.4 that is true BY CONSTRUCTION rather than by
# discipline: the pipeline calls `make ci-checks` as a single step, so a
# check added here reaches CI with no Jenkinsfile edit. It had NOT been true
# by discipline — see ci-checks below for the step CI was silently missing.
#
# Both targets deliberately EXCLUDE *running* the Docker-dependent
# integration tests — but `vet-integration` still type-checks them here, so a
# broken integration-tagged file fails this gate. See `make ci-integration`
# below, and the Jenkinsfile, which skips that stage on the same condition.

# Every gating check EXCEPT the vulnerability scan. Split out of `ci` in
# T13.4 so the Jenkinsfile can invoke this gate as ONE command instead of
# re-listing its steps stage by stage — that re-listing is what #129 records,
# and it had already drifted: `vet-integration` has been in `make ci` since
# T12.1 and appeared nowhere in the pipeline, so the check that closes the
# integration-tag hole never actually reached CI.
#
# Why the scan is NOT in here: the Jenkinsfile's Security stage is strictly
# stronger than the `security` target below. It records govulncheck's exit
# code to build/govulncheck.exit and gates on THAT, whereas this Makefile
# gates on the report file merely existing — and a scan that dies partway
# (unreachable vuln.go.dev on an egress-restricted agent) still leaves a
# well-formed, non-empty, zero-finding JSON file behind. PR #95's review
# caught exactly that. Folding the scan into the command Jenkins calls would
# have downgraded CI's gate to the weaker check and hard-failed the whole
# build on any agent that cannot reach vuln.go.dev, which ADR-0011 section 3
# forbids ("findings UNKNOWN, never no findings"). So: Jenkins runs
# ci-checks, then its own scan. Local `make ci` still runs both, unchanged.
#
# `fmt-check` is placed after `generate` on purpose — see that target's
# comment: it covers ./internal, which contains the gitignored internal/gen,
# so running it before codegen would check a different (smaller) set of files
# on a clean checkout than on a warm one.
# `gate-coverage` is placed AFTER every test target on purpose. It is a
# meta-check on the gate's own shape, not a test — running it last means its
# report describes the set of targets that just ran, and a genuine test
# failure surfaces before the structural complaint about coverage does.
ci-checks: generate tidy fmt-check lint test-domain test-platform vet-integration test-tools test-adapters test-cmd gate-coverage docs-index-check docs-doctest stale-citations lock-check binary-check dockerfile-go-version generate-client lint-web test-web build-web
	go build ./...

# The full local gate: every check CI runs, plus the vulnerability scan.
ci: ci-checks
	$(MAKE) security
	@echo
	@echo "make ci: OK — lint, unit tests, codegen, build, and the security gate all passed."
	@echo "The //go:build integration files ARE compiled here (vet-integration), but NOT executed."
	@echo "Run 'make ci-integration' to actually execute them — if the daemon is down,"
	@echo "that target's own message says how to start it (seconds, not a blocker)."

# The Docker-dependent half: the testcontainers-backed integration and
# concurrency tests that actually prove the no-double-booking invariant.
ci-integration:
	@docker info >/dev/null 2>&1 || { \
	  echo "No Docker daemon reachable YET — which is a thing to fix, not a thing to report."; \
	  echo ""; \
	  echo "  (dockerd >/tmp/dockerd.log 2>&1 &) ; for i in \$$(seq 1 30); do \\"; \
	  echo "    docker ps >/dev/null 2>&1 && break; sleep 1; done; docker ps >/dev/null || tail -20 /tmp/dockerd.log"; \
	  echo "  make ci-integration"; \
	  echo ""; \
	  echo "The loop above is BOUNDED (30s) on purpose: an unbounded 'until docker ps'"; \
	  echo "hangs forever when dockerd fails, which is how the next paragraph became"; \
	  echo "unreachable in the first version of this message."; \
	  echo ""; \
	  echo "On this project's own containers the daemon starts in a few seconds and the"; \
	  echo "suite takes a couple of minutes; the run prints its own test count, so this"; \
	  echo "message deliberately does not carry one."; \
	  echo ""; \
	  echo "If it genuinely cannot start, report the error dockerd gave. Do NOT record the"; \
	  echo "suite as unrunnable: every sprint from T4 to T60 did that, and T61 ran it and"; \
	  echo "found two live production defects behind the disclaimer (a third came from the"; \
	  echo "review of the fix, not from the suite — docs/process/t61-retro.md section 4)."; \
	  exit 1; }
	$(MAKE) test

# Installs every Go-side tool the build needs, into $(go env GOPATH)/bin.
#
# `buf generate` uses LOCAL protoc plugins rather than the Buf Schema
# Registry's remote ones (CLAUDE.md: the BSR is not reachable from every
# environment this repo is developed in), so the four protoc-gen-* binaries
# have to exist on PATH. A package manager does not supply them — the README
# said `brew install buf sqlc gotestsum golangci-lint` and stopped there,
# which left a fresh clone failing at `make generate` with a plugin-not-found
# error that does not say what to install.
#
# Versions come from tools/versions.env (included at the top of this file),
# never `@latest`: CI calls this target, and `@latest` in CI means a build
# that breaks overnight with no commit behind it. golangci-lint is installed
# here too — `go install`ing it is one fewer thing for a package manager to
# get a different version of than the one `make lint` was proven against.
#
# Safe to re-run; `go install` is idempotent.
.PHONY: tools-install
tools-install:
	go install github.com/bufbuild/buf/cmd/buf@$(BUF_VERSION)
	go install github.com/sqlc-dev/sqlc/cmd/sqlc@$(SQLC_VERSION)
	go install gotest.tools/gotestsum@$(GOTESTSUM_VERSION)
	go install github.com/golangci/golangci-lint/v2/cmd/golangci-lint@$(GOLANGCI_LINT_VERSION)
	go install google.golang.org/protobuf/cmd/protoc-gen-go@$(PROTOC_GEN_GO_VERSION)
	go install google.golang.org/grpc/cmd/protoc-gen-go-grpc@$(PROTOC_GEN_GO_GRPC_VERSION)
	go install github.com/grpc-ecosystem/grpc-gateway/v2/protoc-gen-grpc-gateway@$(GRPC_GATEWAY_VERSION)
	go install github.com/grpc-ecosystem/grpc-gateway/v2/protoc-gen-openapiv2@$(GRPC_GATEWAY_VERSION)
	@echo
	@# FIRST, not appended. An appended entry loses to any package-manager copy
	@# already earlier on PATH, which is the exact failure tools-check describes
	@# below ("put that directory FIRST on PATH, or this copy keeps winning") —
	@# so this target used to close by advising the opposite of its own checker.
	@# A shadowing golangci-lint then fails at CONFIG LOAD, before reading any
	@# source, so it reads as a broken toolchain rather than a PATH problem. That
	@# cost CI two cycles on 2026-10-18 and has misled several sessions since
	@# (#364).
	@echo "Installed to $$(go env GOPATH)/bin — put that directory FIRST on your PATH,"
	@echo "so these pinned copies beat any package-manager copy already on it:"
	@echo "    export PATH=\"$$(go env GOPATH)/bin:$$PATH\""
	@echo
	@# And END by running the checker, rather than only telling you to: a
	@# shadowing or unreachable copy is then reported HERE, at install time,
	@# instead of three stages into the next gate. This CANNOT redden a
	@# pipeline that calls `make tools-install` before `make ci-checks`:
	@# tools-check reports and never fails — every one of its branches ends in
	@# an `echo`, so it exits 0 even with MISSING and WRONG lines in its output.
	@# (Both the Jenkinsfile and .github/actions/toolchain already ran
	@# `make tools-check` immediately after this target, for that same reason.)
	@echo "What PATH actually resolves right now (make tools-check):"
	@$(MAKE) --no-print-directory tools-check

# Reports which of the required tools are present, so a new machine finds
# out up front rather than three stages into a build.
tools-check:
	@for t in go buf sqlc gotestsum node npm; do \
	  if command -v $$t >/dev/null 2>&1; then echo "  ok      $$t"; \
	  else echo "  MISSING $$t"; fi; \
	done
	@# golangci-lint gets its VERSION checked, not just its presence, because
	@# presence is not the failure mode. A binary built with an older Go than
	@# go.mod targets refuses to run at all:
	@#
	@#   Error: can't load config: the Go language version (go1.25) used to
	@#   build golangci-lint is lower than the targeted Go version (1.26.9)
	@#
	@# and a package-manager copy earlier on PATH silently shadows the pinned
	@# one `make tools-install` puts in $$(go env GOPATH)/bin. Both happened
	@# here on 2026-10-18: tools-check said "ok golangci-lint" for a shadowing
	@# v2.5.0, a local `make ci-checks` failed for that reason and was read as
	@# green, and CI spent two cycles on it.
	@if command -v golangci-lint >/dev/null 2>&1; then \
	  want="$(patsubst v%,%,$(GOLANGCI_LINT_VERSION))"; \
	  have="$$(golangci-lint --version 2>/dev/null | head -1)"; \
	  case "$$have" in \
	    *"version $$want"*) echo "  ok      golangci-lint $$want";; \
	    *) echo "  WRONG   golangci-lint: tools/versions.env pins $$want, but PATH has"; \
	       echo "            $$have"; \
	       echo "          at $$(command -v golangci-lint). 'make tools-install' installs the pin"; \
	       echo "          into $$(go env GOPATH)/bin — put that directory FIRST on PATH,"; \
	       echo "          or this copy keeps winning and 'make lint' is not the pinned check.";; \
	  esac; \
	else echo "  MISSING golangci-lint (run 'make tools-install')"; fi
	@# The four protoc plugins `buf generate` shells out to. They are NOT
	@# installed by `brew install buf sqlc …`, they are `go install`ed, and
	@# their absence is the first thing a fresh clone hits: `make up` ->
	@# `generate-client` -> `make generate` -> `buf generate` -> "plugin not
	@# found". `make tools-install` installs them.
	@for t in protoc-gen-go protoc-gen-go-grpc protoc-gen-grpc-gateway protoc-gen-openapiv2; do \
	  if command -v $$t >/dev/null 2>&1; then echo "  ok      $$t"; \
	  else echo "  MISSING $$t (run 'make tools-install'; needs $$(go env GOPATH)/bin on PATH)"; fi; \
	done
	@if docker info >/dev/null 2>&1; then echo "  ok      docker (daemon reachable)"; \
	 else echo "  MISSING docker daemon (integration tests + make up unavailable)"; fi
	@if command -v k6 >/dev/null 2>&1; then echo "  ok      k6 (optional, load tests)"; \
	 else echo "  absent  k6 (optional — only needed for 'make loadtest')"; fi
