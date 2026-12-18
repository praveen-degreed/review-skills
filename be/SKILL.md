---
name: review-prs-be
description: >-
  Deep, high-signal pull-request review for the Degreed Coach Builder
  Python/FastAPI backend (Azure OpenAI, Redis, LiveKit voice, DataDog). Runs up
  to 12 specialized agents, each with its own model, covering code quality, OWASP LLM Top 10 security,
  prompt-injection & voice/agent safety, async/memory performance, LLM-output
  fairness, Redis patterns, LangGraph state/lock/checkpointer correctness,
  vector-search semantics, cross-repo .NET and frontend contract drift, blast radius, and
  test coverage — then validates every finding with an adversarial second pass
  and a final judge before posting. Use this when asked to "review a PR / pull request", "check a
  PR", "is this PR ready", or "review this PR --deep". Pass --deep for two
  independent reviewers + consensus on high-risk PRs.
---

# review-prs

High-signal PR review for the **Degreed Coach Builder** (Python 3.12 / FastAPI / Azure OpenAI / Redis primary data store / LiveKit voice / DataDog) against project conventions, OWASP LLM Top 10, async/memory patterns, LLM-output fairness, and cross-repo contracts.

**MANDATORY GATE (read before anything else).** You are the orchestrator, not a reviewer. Before you write any review text you must have called the **Agent tool** at least for `py-change-analyst` and `py-code-reviewer`, and you must call `py-judge` on the findings before you decide. Thinking "this PR is only 30 lines, I can check it myself" is exactly the case this gate exists for: on a small PR the baseline agents are cheap, and without them the review is not valid. A review with no Agent calls is discarded by the harness and never approves. Reviewing the code yourself is allowed only in addition to the agents, never instead of them. Every Agent call must carry real review work: never launch an agent to test that agents work (a "reply OK" ping cost about 27K tokens on #474). Before `py-judge` you must also run `scripts/verify-citations.sh` once on the merged findings (Phase 4, Step 0): it is free, and on #474 it was skipped and the judge re-opened every cited line instead. (Measured on degreed-assistant #473: with this rule only in a later phase, the model checked a 2-file PR itself, ran no agent, and posted a comment-only review.)

**Design principle (read first):** *We only want HIGH-SIGNAL findings.* A false positive erodes trust and wastes a senior engineer's time. Every finding must be backed by a verified source line and survive an independent validation pass. When uncertain whether an issue is real, **do not report it.** Better to miss a theoretical issue than to flood the review with noise.

---

## Execution Flow

### Phase 0 — Setup & Pre-flight Gate

Parse the PR URL/number to extract OWNER, REPO, PR_NUMBER. Default repo = `degreed/degreed-coach-builder`.

```bash
gh pr view <number_or_url> --json url,state,isDraft,author,reviews
```

**Pre-flight skip conditions** (stop early, do not spawn agents) — report why and exit, ending your final answer with the single line `DEX_VERDICT: skip` (no review was done; the harness uses it to tell a deliberate stop from a shortcut):
- PR is `CLOSED` or `MERGED`
- PR is a **draft** (unless the user explicitly asks to review a draft)
- This skill already posted a review on the current HEAD SHA (avoid duplicate reviews)
- PR head is an **untrusted fork** — review the diff but NEVER run with write credentials or auto-post

**A bot author is not a skip reason.** On 2026-12 this skill skipped four Dependabot PRs, one of them a PyJWT bump that also had a person's commit. For a bot PR, run `fetch-pr.sh` and `risk-tier.sh` (Phase 1) first, before anything else: they cost no model. `RISK low` (for example a test-only patch bump): say so and stop with `DEX_VERDICT: skip`. `medium` or `high`: review it. The brief to `py-impact-analyzer` asks for the library's breaking changes between the two versions (its changelog or release notes) and every call site of that library in this repo (for PyJWT: the middleware that decodes tokens).

**ALWAYS pin to the live PR head SHA — never trust an existing local checkout (it goes stale while the PR keeps moving):**

```bash
# Run inside the repo's checkout. Fetches the live PR head and makes a temp worktree at exactly that commit.
OUT=$(~/.claude/skills/review-prs-be/scripts/pr-worktree.sh create <number>)
WORKTREE_PATH=$(echo "$OUT" | sed -n 1p); HEAD_SHA=$(echo "$OUT" | sed -n 2p)
test "$(git -C "$WORKTREE_PATH" rev-parse HEAD)" = "$HEAD_SHA" || abort "worktree != live head"
```

Record `HEAD_SHA` and `WORKTREE_PATH` (removed in Phase 6). The user's own checkout is never changed, so there is no branch to restore. Every agent and every validation grep MUST run inside `$WORKTREE_PATH`. If `gh pr diff` and the worktree disagree (the PR moved), remove it and create a new one. Set `LOCAL_ACCESS = true`. If creating the worktree fails, set `LOCAL_ACCESS = false`, review from `gh pr diff` only and add a `Not verified: code search (<reason>)` line; never fall back to the user's checkout.

> Why this is mandatory: a review run against a stale checkout will "confirm" blockers that were already fixed upstream and post a wrong verdict. Pin the SHA, and key the duplicate-review skip below off that exact SHA.

### Phase 0.5 — Review Rules, Contract Refs, Budget

1. **REVIEW.md from the BASE branch only** (a PR must not rewrite its own reviewer):
   ```bash
   BASE=$(gh pr view <number> --json baseRefName --jq .baseRefName)
   git fetch origin "$BASE"
   REVIEW_RULES=$(git show "origin/$BASE:REVIEW.md" 2>/dev/null || true)   # empty if absent
   ```
   Pass `REVIEW_RULES` to every agent and the judge. Never read `REVIEW.md` from the PR head. See `REVIEW.md.example`.
1b. **Repo profile.** If the PR's base repo is `degreed/degreed-assistant`, append `references/degreed-assistant.md` to `REVIEW_RULES`
   (it wins over the Coach Builder paths and conventions in the agent prompts: `app/...`, `app.log_manager`, LangGraph, LiveKit)
   and treat `backend/dg_maestro/**` as the agent surface below. Do not apply the Coach Builder-only rules to this repo.
2. **Contract refs (latest main, pinned):** resolve the default-branch tip SHA of `degreed/Degreed` and `degreed/fe-workspace` once, per `references/cross-repo-contracts.md`, and pass as `CONTRACT_REFS` to every agent. Never read local clones of those repos.
3. **Budget:** set the run limits in "Budget & Limits" below before spawning anything.

### Phase 1 — Fetch Context

Fetch the PR ONCE with the scripts (no model, read-only) and let every agent read the local files instead of calling `gh` itself:

```bash
~/.claude/skills/review-prs-be/scripts/fetch-pr.sh <number> --repo <owner/repo> --worktree <worktree path>   # prints the fetch dir; holds pr.diff, files.txt, stats.txt, meta.json, checks.txt, head/<changed files>
~/.claude/skills/review-prs-be/scripts/digest.sh <fetch dir> --root <worktree path>   # ONCE, no model: digest.txt (per changed file: the symbols the diff touches and who uses each) and diffs/<file>.diff (one diff per file); agents read these instead of searching and re-reading the whole diff
~/.claude/skills/review-prs-be/scripts/triage.sh <fetch dir>         # SIZE, KIND, HINTS, TIER, BASELINE (deterministic first look; the CHANGE_BRIEF `risks:` refines it)
~/.claude/skills/review-prs-be/scripts/risk-tier.sh <fetch dir> --stack be   # RISK high|medium|low, WHY, APPROVE allowed|human; also writes <fetch dir>/risk.txt. Decides WHO may approve, not how deep the review is
~/.claude/skills/review-prs-be/scripts/ci-failures.sh <fetch dir>    # only when checks.txt is not empty: WHY CI failed (pytest/ruff), so a review never says "CI red" without a cause
```

Call each script by its absolute path as one command (no `cd`, no variables). Fall back to `gh pr view` / `gh pr diff` only if `fetch-pr.sh` fails. For a very large diff, do NOT inline it into agents: give them the fetch dir and the worktree path and have them read `pr.diff` and `head/<path>`.

### Phase 1.3 — Change Understanding (BEFORE any review)

Two steps, cheap first:
1. **`py-change-gatherer`** (haiku) collects the raw facts: the linked ticket (keys `[A-Z][A-Z0-9]+-[0-9]+` from title, branch, body, commits, comments, read with `jira issue view <KEY> --plain` and `--raw` for linked issues and parent), the PR description (a bot-generated body is marked and ignored for intent), full commit-message bodies, the PR author's own comments, and docs in the diff. It returns `SOURCE_FACTS`. If `jira` is unavailable it records `ticket: unavailable`; it never invents ticket content.
2. **`py-change-analyst`** (opus) receives `SOURCE_FACTS`, reads the changed code, its callers and callees, and the code being replaced, and returns the `CHANGE_BRIEF` (goal, mechanism, success metric, evidence given, intended trade-offs, invariants, assumptions, libraries/APIs touched, code paths to trace, shared-code candidates, open questions). It does not re-fetch what the gatherer already collected.

Every later agent, the validators and the judge receive the `CHANGE_BRIEF`. The brief's `assumptions` and `shared_candidates` are unverified and agents must check them before relying on them. If either step fails, continue with the PR title/body and mark the footer "change brief unavailable"; do not skip the review.

### Phase 1.4 — Complexity Score → Auto Deep Mode

Compute a score to decide depth automatically (no manual flag needed):

| Signal | Points |
|--------|--------|
| >20 files changed | +5 |
| >500 lines added/deleted | +3 |
| Touches `app/api/`, `app/llm/`, `app/db/redis_*`, `app/realtime/`, `app/services/validation` | +2 each |
| Touches `app/agents/**` (LangGraph graph/nodes/state/session-lock/checkpointer) or a new `app/services/<feature>/` package | +2 each |
| degreed-assistant: touches `backend/dg_maestro/**` (delegate agents: pause/approval, streaming, scope, identity, liveness) | +2 each |
| Redis schema / vector store / vector-threshold / Pydantic request-response model change | +2 |
| Prompt template / guardrail / tool-schema change | +2 |
| New dependency in requirements.txt | +1 |

**Hard overrides (force deep mode regardless of score):** any change to auth (`security_validation`, `internal_auth`, middleware, `cookie_manager`), `server.py`, `settings.py`, `redis_manager`, `log_manager`, `api/__init__.py`, anything under `app/agents/**` (stateful LangGraph agents, session locks, checkpointers), or files matching `prompt|sanitiz|auth|translat|session_lock|checkpoint|circuit|breaker`.

**Score ≥ 7 OR any hard override → run Deep Mode** (`references/deep-mode.md`). Otherwise standard mode. Tell the user which mode was selected and why.

**Check the override against the file list, do not eyeball it.** Match every changed path against the override pattern (for example `git diff --name-only | grep -E 'prompt|sanitiz|auth|translat|session_lock|checkpoint|circuit|breaker'`). Any hit means Deep Mode, and the review header names the matching path. (PR #2120 changed `app/services/translation/*` and still ran in standard mode; `translat` is on this list.) A review that prints `Mode: standard` while the grep has a hit is invalid and must not approve.

### Phase 1.5 — Review History

```bash
gh api repos/$OWNER/$REPO/pulls/$PR_NUMBER/reviews
gh pr view $PR_NUMBER --json comments
```

Build a context map (FIXED / STILL OPEN / PARTIALLY FIXED) for every prior finding and pass it to all agents. **Agents must NOT re-raise FIXED issues** — they may only verify a carry-forward is still present or escalate it.

### Phase 2 — Agent Reviews (Parallel)

Launch the specialized agents IN PARALLEL (Agent tool, background), each with `subagent_type` = its name below. The agent definitions live in `agents/<name>.md` (installed to `.claude/agents/`) and carry their own model, effort, turn cap and read-only tool settings; do not override them. Each receives, in the task prompt: the shared context from `references/agent-prompts.md` (diff, review-history map, worktree path), `REVIEW_RULES`, `CHANGE_BRIEF`, `CONTRACT_REFS`, and the relevant reference files. Every reviewer reads `CHANGE_BRIEF` first and reviews the code against the change's goal, not just a checklist.

**Pick the reviewers from what the change does, not from its size or paths.** Every step of the pipeline runs on every PR (understand the change, select reviewers, review, dedup, validate, judge, post). Only *which reviewers run* depends on the change. Measured reason: a 2-file, +30/-1 PR ran 12 agents and about 6M tokens, far out of proportion.

1. Read the `risks:` line of the `CHANGE_BRIEF` (written by `py-change-analyst`): the things this specific change could break, each tagged with a category and the code it concerns.
2. For each risk the brief lists, run the one reviewer that can check it, with no exceptions: a flagged risk whose reviewer you skip is a gap in the review, not a saving. (On #474 the review named a contract risk for fe-workspace#4710 and then skipped `py-contract-checker`; that is why it could not approve.) A reviewer with no risk mapped to it does not run. The way to keep a review cheap is for the analyst to list only risks this diff really creates, not to skip the reviewer afterwards.

| Risk category in the brief | Reviewer |
|---|---|
| `logic` (conditions, edge cases, error and cancel paths, async) | `py-logic-reviewer` |
| `contract` (a model, enum, field or stream part another repo reads) | `py-contract-checker` |
| `security` (untrusted input, auth, secrets, prompt injection, data exposure) | `py-code-reviewer` + `py-architecture-reviewer` (trust boundary) |
| `state` (sessions, locks, retries, multi-pod, pause/resume, approvals, streaming) | `py-agent-graph-reviewer` (on degreed-assistant: section 3 of its repo profile) |
| `tenancy` (org/user scoping of Redis keys, cache, conversations) | `py-architecture-reviewer` |
| `blast-radius` (shared code, callers, config) | `py-impact-analyzer` |
| `llm-behavior` (prompt, persona, masking, language, guardrails) | `py-fairness-reviewer` |
| `voice` | `py-voice-reviewer` |
| `library` (a library or SDK newly or differently used) | `py-docs-conformance` |
| `tests` (new behavior with no test, or weak tests) | `py-test-analyzer` |
| `duplication` (new helper that may exist already) | `py-reuse-finder` |
| `design` (the change works around the root cause, or touches timeouts, retries, cancellation, concurrency, caching or shared state) | `py-design-advisor` (non-blocking; see "Design pass" below) |
| `style` or no risk beyond the baseline | none extra |

**Always-run rules (they do not depend on the brief listing a risk).** The analyst can miss a risk; these triggers are read from the diff, so a missed risk cannot skip a reviewer:
- `py-design-advisor` runs when the diff contains `wait_for`, `asyncio.timeout`, `gather`, `create_task`, `Semaphore`, `CancelledError`, a `retry`/`attempt` loop, a `ContextVar`, or a cache read/write, or when the brief's `root_cause` says `works around it`.
- `py-docs-conformance` runs on the same triggers (retry, batching, cancellation and I/O performance are in its remit).
- `py-reuse-finder` runs on any code change; `py-test-analyzer` runs when test files change.
- Coverage: the posted review carries one line `Coverage: all <n> selected reviewers ran` or `Missing coverage: <agent list> (skipped or failed)`. A skipped or failed reviewer never reads as a pass: if any reviewer is missing, the verdict can not be APPROVE (nor Ready for human approval); post comment-only, never REQUEST CHANGES.
- Before posting, print a line `Required reviewers: <list> | ran: <list>`. If a required reviewer did not run, the review is comment-only, never APPROVE. A reason like "no mapped risk" is not valid for a reviewer in this list.

**Design pass.** `py-design-advisor` is the senior-architect step. It answers "is this the right design?" and returns a `DESIGN_RECOMMENDATION` (root cause, what the change does not cover, at least two alternatives with trade-offs, primary-source references, one recommendation, what to measure first). It never blocks and never changes the verdict. Its output is posted as the "Design recommendation" section (see `references/review-template.md`) whenever it ran; when the root cause is only worked around, the section is always posted, even if the review approves.

**Research hand-off.** The advisor starts from `references/patterns.md` (the repo's agreed patterns) and cites a pattern by name when one applies. If its `unverified` list is not empty, or choosing between options needs measurement or a comparison it could not finish in its turn budget, the review adds one line under the design section: `Deep research recommended: <the exact question>. Run /research <question>`. The review never starts that research itself (it costs tokens and the result is a file the author decides to keep). The result goes to `research/<topic>/README.md` in the repo. Once the team decides, add the outcome to `references/patterns.md` so the next review can name the pattern instead of re-deriving it.

**The orchestrator never reviews the code in place of the agents, whatever the PR size.** Even a 1-file PR runs the baseline: `py-change-analyst`, `py-code-reviewer` and `py-judge` (cheap, and the only way the review can APPROVE). A review the orchestrator wrote alone, with no agents, is comment-only. **Never run the PR's tests, `pytest`, `ruff` or any code from the PR** (the review runs read-only and such calls are denied); take test and lint results from `checks.txt` and `ci-failures.sh`, and put "tests not run by this review; CI result: ..." under `Not verified`.

`py-code-reviewer` (baseline quality) and the judge always run. `py-simplifier` runs only on a PR with more than 10 changed files or when the brief lists `duplication`. Print the risks you found, the agent chosen for each, and the agents skipped with the reason, at the top of the review. If the brief is unavailable, fall back to the full table below. A complete run of the selected reviewers can still APPROVE; an unresolved risk with no reviewer able to check it is a `Not verified` item and makes the review comment-only, and so does any risk whose mapped reviewer did not run.

| # | Agent | Model | Focus |
|---|-------|-------|-------|
| 1 | `py-code-reviewer` | sonnet | endpoint patterns, typing, dead code, memory patterns |
| 2 | `py-logic-reviewer` | opus | logic, async, OWASP LLM01/02/05/06/07/09/10, prompt injection |
| 3 | `py-test-analyzer` | sonnet | test quality, coverage, fixtures, CI-will-fail checks, eval tests |
| 4 | `py-simplifier` | sonnet | pythonic idioms, reuse, performance (NON-BLOCKING) |
| 5 | `py-architecture-reviewer` | opus | SOLID, data layer, reuse/duplication (astdup), LLM trust-boundary & agent safety |
| 6 | `py-impact-analyzer` | opus | in-repo consumer chains, prompt chains, blast radius |
| 7 | `py-fairness-reviewer` | sonnet | LLM-output fairness/bias, language parity (conditional) |
| 8 | `py-voice-reviewer` | sonnet | LiveKit/realtime turn/interruption/budget, voice DTO breakage (conditional) |
| 9 | `py-agent-graph-reviewer` | opus | LangGraph state/reducer, lock TTL vs budget, checkpointer I/O, circuit breakers, vector distance-vs-similarity (conditional). On degreed-assistant it runs when the diff touches `backend/dg_maestro/**` and reviews the delegate-agent surface (pause/approval stash, streaming, scope, liveness) per `references/degreed-assistant.md` |
| 10 | `py-contract-checker` | opus | Python vs .NET `degreed/Degreed` and frontend `degreed/fe-workspace` contract breaks at pinned latest-main SHAs (conditional) |
| 11 | `py-docs-conformance` | opus | code vs the official docs of the libraries/APIs it uses; documented or built-in alternatives; loop, batching, retry and I/O performance (conditional, see below) |
| 12 | `py-reuse-finder` | sonnet | existing shared helpers/modules the new code duplicates or bypasses, with a concrete replacement (runs on any code change) |
| 13 | `py-design-advisor` | opus | senior-architect pass: root cause vs workaround, uncovered paths, alternative designs with primary-source references, one recommendation, related issues in code the PR relies on (non-blocking; see "Always-run rules") |

The model map is a starting hypothesis; tune it with the eval in "Tuning" below. Reviewers report everything they can evidence and tag severity; they do not self-filter (instructions to be conservative suppress real findings). Filtering happens in Phases 4-4.6.

Agent 12 (`py-reuse-finder`) runs on every PR that changes code (skip for docs-only or test-only PRs). Agent 11 (`py-docs-conformance`) runs only when `CHANGE_BRIEF.libraries_apis` lists a library, SDK or service the diff actually calls, or the diff has hot loops/batching/retry code; it is the most expensive reviewer, so skip it for pure refactors and config edits. Only they (and `py-architecture-reviewer` for reuse) look for existing shared code or check docs conformance; the other reviewers are told not to, so the work is not repeated. Agents 7, 8, 9, and 10 are **conditional** — spawn only when the diff touches the relevant surface (prompt templates / identity interpolation / multilingual for fairness; `realtime`/voice/agent-session for voice; `app/agents/**`, session locks, checkpointers, circuit breakers, or vector-threshold logic for agent-graph; request/response models, enums, SSE events, or API response shapes for contract-checker). Each agent returns raw, unfiltered findings in the standard finding format (see below).

### Phase 3 — Dedup Stage (NEW — before filtering)

The agents overlap (code + logic + architecture often flag the same site). Merge before filtering:
- **Deterministic merge** only on identical `(file, source_line)`.
- **Narrow LLM merge** only if same `(file, function, issue_class)` AND `|line_a − line_b| ≤ 5` AND both describe the same source construct. Use **max severity**, credit all agents (agreement count = a confidence signal).
- "Related" findings are cross-referenced, never merged. **When in doubt, do not merge.**

> **Dedup-failure fallback (graceful degradation):** the dedup step is a single agent and can fail (timeout, stall, socket error). If it errors or returns nothing, **do NOT abort** — skip merging, carry the raw findings straight into Phase 4 validation, and note "dedup skipped — validating unmerged set" in the run log. Validation is per-finding, so unmerged near-duplicates cost a little extra work but never lose a finding; collapse any surviving duplicates by hand in Phase 5. Never let a dedup failure block the verdict.

### Phase 4 — Validation Second Pass (NEW — the core anti-false-positive step)

**Step 0, free:** before any validator runs, check every finding's citation with `scripts/verify-citations.sh <fetch dir> 'path:line=token' ...` (one call, one quoted argument per finding; `token` is the identifier the finding relies on). A finding whose line does not exist or does not contain its token is re-located or dropped. Only then launch model validators, and only for findings of Medium severity or higher; Low findings that passed the script check go straight on.

For EACH surviving finding, launch a parallel validation sub-agent (Agent tool, `model: "sonnet"`, prompt from `references/agent-prompts.md` Validation Sub-Agent) given only: the PR title/description, the `goal` and `intended_tradeoffs` lines of the `CHANGE_BRIEF`, and that single finding. Its job is to **re-open the actual source file and confirm or kill** the finding — adversarially (try to falsify it).

- It must quote the verified **source line** (not a diff offset). If it cannot point to a line, the finding is dropped.
- It assigns a **confidence 1–10** and a verdict: `TRUE_POSITIVE / LIKELY_TP / LIKELY_FP / FALSE_POSITIVE / OUT_OF_SCOPE`.
- It flags `ACTIVELY_HARMFUL` if the finding's suggested fix would introduce a new bug (veto).

This pass is what kills the diff-line-vs-source-line false positive and hallucinated findings.

### Phase 4.5 — Practical Filter

Apply `references/decision-rules.md`:
1. Drop anything matching the **Precedents list** (known-intentional patterns).
2. Hard-drop validation confidence **< 8** (standard) / **< 7** (deep mode).
3. Apply threat-model-relative severity (±1 levers).
4. Apply the 4-axis filter (probability × impact, tempered by cost-of-fix and verifiability).

Record every dropped/downgraded finding with its reason for the report.

### Phase 4.6 — Judge (final decision)

Run `py-judge` (opus, medium effort) once over all findings that survived Phase 4.5. Input: `CHANGE_BRIEF`, PR title/description, `REVIEW_RULES`, and each finding with its validator verdict and cited code snippet (not the full diff). Output per finding: `CONFIRMED / REFUTED / UNCERTAIN`, final severity, rank, and merge of same-root-cause findings. Only `CONFIRMED` findings go into the review; `REFUTED` ones are listed in the dropped log with the judge's reason.

**Escalation (sparingly):** re-judge a finding with `py-judge-escalation` (fable) only when ALL hold: the judge said `UNCERTAIN`, severity is High or Critical, and the finding touches a high-risk path (the Phase 1.4 hard-override list). Cap at `MAX_ESCALATIONS` (default 3) per review, highest severity first. A finding still `UNCERTAIN` after escalation goes into the review as "Needs human check" with its `human_check` line, never silently dropped, never counted as a blocker on its own.

**Judge failure:** if `py-judge` errors or returns nothing, fall back to the Phase 4.5 result, note "judge skipped" in the footer, and do not auto-post a formal verdict (same rule as the Safety Guardrail).

### Phase 4.7: Dismissed findings

Dismissal memory (`<skill dir>/scripts/dismissals.sh`). Before posting, for each remaining Medium/Low finding: write the one-line summary (no line number, at least 20 characters) to `<fetch dir>/dismiss-summary.txt` with the **Write tool** (never a heredoc or an argument: it is PR text, and `$(...)`, backticks or a fake heredoc terminator would run), then run as its own Bash call, with path, category and severity single-quoted (skip the finding if the path contains a single quote):
```bash
<skill dir>/scripts/dismissals.sh check OWNER/REPO '<path>' '<category>' '<medium|low>' < <fetch dir>/dismiss-summary.txt
```
Exit 0 means a person dismissed it earlier: drop it and count it. Exit 2 means the summary was too generic: keep the finding. **Critical and High findings are never checked and never dropped** (any category); severity is part of the match, so a dismissed Medium never hides the same issue at High. When n > 0, add the line `Suppressed <n> previously dismissed finding(s)` just above the footer line, so nothing is silent; it is not a Coverage line and never replaces the Coverage line. When the user says a finding is a false positive or wont-fix, run the same command with `add` instead of `check` (optional `[days]` after the severity; default 30, then it expires); `dismissals.sh list` shows what is stored.

### Phase 5 — Compose & Post

1. Format `CONFIRMED` findings into the 18-category template (`references/review-template.md`). Add the "Design recommendation" and "Related issues found" sections from `py-design-advisor` as they are (advice: they skip dedup, validation and the judge, and never change the verdict). Add a footer: the change brief sources (ticket key or unavailable), models used per agent, agent count and escalations, and `verified against Degreed@<sha7>, fe-workspace@<sha7>` from `CONTRACT_REFS`.
2. Apply APPROVE / REQUEST CHANGES criteria (`references/decision-rules.md`), then the **risk rule**: this skill approves only when `risk.txt` says `RISK low`. On `medium` or `high`, a review that would otherwise approve is posted with `--comment` and ends `**Review result:** Ready for human approval`, naming who should approve (for `high`, the code owner of the path in `WHY`). The reason: the skill posts from a person's login, so GitHub counts its approval as that person's. Put the `RISK` and `WHY` lines at the top of the review as `**Risk:**`. You may raise the tier with a reason from the CHANGE_BRIEF `risks:` (for example `llm-behavior` or `tenancy` the script did not see). Never lower it. Raise a `low` tier to `medium` when a `design` risk is listed and the change touches timeouts, retries, cancellation or concurrency in `app/services/**` or `app/agents/**`: the script only sees paths and size, so it cannot see that such a change decides whether work is kept or discarded.
3. **Post automatically; do not ask for confirmation.** The request to review the PR is the authorization. Only the Safety Guardrail below limits what is posted: a complete review on a trusted (non-fork) PR is posted with its APPROVE (low risk only) / READY FOR HUMAN APPROVAL / REQUEST CHANGES decision; anything else is surfaced as described there.
4. Post:

```bash
# APPROVE
gh pr review $PR_NUMBER --approve --body "$(cat <<'EOF'
<formatted review>
EOF
)"
# READY FOR HUMAN APPROVAL (clean review, risk medium or high)
gh pr review $PR_NUMBER --comment --body "$(cat <<'EOF'
<formatted review>
EOF
)"
# REQUEST CHANGES
gh pr review $PR_NUMBER --request-changes --body "$(cat <<'EOF'
<formatted review>
EOF
)"
```

Post **one comment per unique issue** (no duplicates). Only attach a committable suggestion when it fixes the issue *entirely*; for larger fixes, describe without a suggestion block.

**Safety Guardrail:** if `gh` fails, the diff is incomplete, an agent errors, or the PR is an untrusted fork — post nothing with `--approve`/`--request-changes`; surface findings as "Review Incomplete — Manual Decision Required." (For an untrusted fork, show them to the requester only and post nothing to the PR. For an incomplete review on a trusted PR, post them as a plain `gh pr review --comment`, never a decision.)

### Phase 6 — Log the run and clean up

First log the run (metadata only, never PR text; always exits 0, never blocks): `~/.claude/skills/review-prs-be/scripts/review-log.sh --repo <OWNER/REPO> --pr <PR_NUMBER> --stack be --tier <risk.txt tier> --verdict approve|request_changes|comment|skip --findings <n posted> --agents-run <csv> --agents-skipped <csv> --duration-s <seconds>`. Then:

Remove the temp worktree after posting, and also when the review ends early, aborts or posts nothing:

```bash
~/.claude/skills/review-prs-be/scripts/pr-worktree.sh cleanup "$WORKTREE_PATH"
```

The script removes only a `review-wt-<number>.*` directory directly inside the temp dir and refuses anything else; if it errors, say so in one line and never retry with a broader `rm`. If deep mode created a team, tear it down. Report completion.

---

## Budget & Limits

Set before Phase 2 and print in the footer, with the tokens each agent reported (the harness returns a token count per agent; sum them and show the total):

| Limit | Default | Notes |
|-------|---------|-------|
| Reviewer agents | gatherer + analyst + those selected by Phase 2 (max 12) | each also capped by its `maxTurns` |
| Validators | one per finding that survives dedup; cap 40, highest severity first | |
| `MAX_ESCALATIONS` | 3 | fable judge calls |
| Fix-review loops | 3 rounds | after 3, stop and ask for a rethink instead of looping |

Hard caps for the harness (set in the environment that runs the review): `CLAUDE_CODE_MAX_SUBAGENT_SPAWN_DEPTH`, `CLAUDE_CODE_MAX_CONCURRENT_SUBAGENTS`, and `max_budget_usd` when running via the Agent SDK. If a cap is hit, mark the review PARTIAL and do not auto-post.

Agent `tools` cannot restrict Bash to specific commands, so read-only Bash is by instruction. For enforcement add `permissions.deny` rules in the runner's settings, e.g. `Bash(git push *)`, `Bash(git commit *)`, `Bash(gh pr merge *)`, `Bash(gh pr review *)` (posting is done only by the orchestrator in Phase 5).

## Tuning (eval before changing models)

The model map is a hypothesis. Re-run a PR with known findings (a past PR with confirmed High bugs) with each agent at two models, record recall, false positives and cost, and keep the cheapest model that still finds that agent's bugs. Check the judge keeps the known bugs and drops noise; move to a stronger judge only if the eval shows it finds more.

---

## Standard Finding Format

```
FINDING:
  category:   <one of the 18 categories>
  severity:   Critical | High | Medium | Low | Cosmetic
  confidence: 1-10            (set by validation pass)
  verdict:    TRUE_POSITIVE | LIKELY_TP | LIKELY_FP | FALSE_POSITIVE | OUT_OF_SCOPE | ACTIVELY_HARMFUL
  file:       <path>
  line:       <SOURCE file line — verified by opening the file, NOT a diff offset>
  title:      <short>
  detail:     <correct vs incorrect, why it matters>
  owasp:      <LLM01-LLM10 or N/A>
  evidence:   <project-file: quoted line>   (no claim without a citable line)
```

---

## Deep Mode

Auto-triggered by Phase 1.4, or forced with `--deep`. Two independent reviewers (one **adversarial challenger**) + consensus + a single impact-analyzer run + a Stage-2 self-critique. See `references/deep-mode.md`.

---

## References

| File | Purpose | When Loaded |
|------|---------|-------------|
| `agents/*.md` | `py-change-gatherer`, `py-change-analyst`, the 12 reviewer agents + `py-judge` + `py-judge-escalation` (model/effort/tools frontmatter; installed to `.claude/agents/`) | Phase 2, 4.6 |
| `references/agent-prompts.md` | Shared context template, shared security/reuse addendum, validation sub-agent prompt | Phase 2, 4 |
| `REVIEW.md.example` | Template for repo-level review rules (read from the base branch) | Phase 0.5 |
| `references/decision-rules.md` | Confidence cutoff, precedents, severity levers, approve/reject criteria | Phase 4–5 |
| `references/review-template.md` | GitHub review template (18 categories) | Phase 5 |
| `references/deep-mode.md` | Adversarial 2-reviewer consensus + self-critique protocol | Phase 1.4 (deep) |
| `references/degreed-assistant.md` | Repo profile for `degreed/degreed-assistant` (layout, conventions, the Maestro agent surface); wins over the Coach Builder patterns | Phase 0.5 (that repo only) |
| `references/codebase-patterns.md` | Project correct/wrong patterns + valid-not-findings | Phase 2 (all agents) |
| `references/python-patterns.md` | Python/FastAPI/async anti-pattern reference | Phase 2 (agents 1,2,4) |
| `references/llm-security-checks.md` | OWASP LLM taxonomy, per-tool abuse, agentic/voice threat model | Phase 2 (agents 2,5,8) |
| `references/cross-repo-contracts.md` | Pinned latest-main contract checks vs `degreed/Degreed` (.NET) and `degreed/fe-workspace` | Phase 0.5, 2 (agent 10) |
| `references/fairness-checks.md` | Inference-time LLM-output fairness & language-parity checks | Phase 2 (agent 7) |
| `references/voice-checks.md` | LiveKit/realtime agent review checks | Phase 2 (agent 8) |
| `references/agent-graph-checks.md` | LangGraph state/reducer, lock-TTL, checkpointer I/O, circuit-breaker, cross-mode resume | Phase 2 (agent 9) |
| `references/vector-checks.md` | Cosine distance-vs-similarity, threshold parity, `.format()` param-drop, embedding dims | Phase 2 (agents 9, 5) |
| `references/astdup.py` | Stdlib AST-skeleton duplicate/near-dup detector | Phase 2 (agent 5) |
