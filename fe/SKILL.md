---
name: review-prs
description: >
  Frontend PR review with GitHub integration for Angular 22/TypeScript codebases.
  Triages the PR, runs only the relevant review agents, and checks patterns,
  accessibility (WCAG 2.2 AA), Apollo design system, RxJS, memory leaks, and test
  quality. Use when asked to review a PR, check a PR, or given a GitHub PR URL — even
  without the word "review." Posts one organized review (category scoreboard, things to address) with a final
  approve / request-changes decision. Not for backend PRs, docs-only changes, or generated/lock files.
license: MIT
compatibility: >
  Requires GitHub CLI (gh) installed and authenticated. Designed for Claude Code
  with multi-agent support (Agent, Team*, Task* tools).
allowed-tools: Bash Read Glob Grep Agent Task* Team*
metadata:
  author: praveen-degreed
  version: "2.11"
  argument-hint: "[--deep] <PR_URL> [<PR_URL2> ...] | --local [BASE]"
  handoffs: "dgx-test-runner (Run Tests), simplify (Simplify Code)"
---

# Review PRs (Frontend)

**MANDATORY GATE (read before anything else).** You are the orchestrator, not a reviewer. Before you write any review text you must have called the **Agent tool** for every agent the triage plan lists (a plan of `none`, config or docs only, is the one exception). Thinking "this PR is small, I can check it myself" is exactly the case this gate exists for: the triage already makes small PRs cheap (one combined reviewer for a tiny PR), and without the agents the review is not valid. A review with no Agent calls is discarded by the harness and never approves. Reviewing the code yourself is allowed only in addition to the agents, never instead of them.

Frontend-focused PR review for Angular 22, TypeScript, Apollo Design System, and Degreed FE workspace patterns. Standalone: everything it needs ships in this skill.

## Usage

```
/review-prs <PR_URL>                    # Standard: triaged, only relevant agents
/review-prs --deep <PR_URL>             # Deep review (2 reviewers x 5 agents)
/review-prs --local [BASE]              # No PR: review the local diff against BASE (default origin/main), print the review, post nothing
# Huge PRs (>1500 added or >50 files) are auto-split into review units, reviewed fully, consolidated and posted as one review
```

## Local mode (`--local [BASE]`)

Use it before a PR exists. Run from inside the checkout to review. All steps run as for a PR, with these changes only:

- Step 0.1-0.2: run `<skill dir>/scripts/fetch-pr.sh --local [BASE]` from the checkout. It writes the same fetch dir from git: the diff from the merge-base with BASE to the working tree (committed, staged, unstaged and untracked files), `meta.json` with `"local": true`, and `head/` from the working tree. Do not run `pr-worktree.sh`: the checkout itself is `Checkout:` and the `--root` / worktree argument of `review-scan.sh`, `digest.sh` and `standards.sh` (it is read-only for the whole review). If fetch-pr.sh says `no changes against <BASE>`, say so and stop.
- Step 0.6: there is no `checks.txt`, so the CI line is `Not verified: CI status (local review, no PR)`. Do not run `ci-failures.sh`.
- Step 1: there is no PR body and no prior review. Take the intent from the branch name, the commit messages (`git log <mergeBase>..HEAD` with `mergeBase` from `meta.json`) and the user's request. Skip `gh api .../reviews`.
- Step 4: write and lint `review.md` the same way (lint skips the head-moved check without `pr-ref.txt`). Do not post with `gh`. Print the review in the conversation. Use the same result line, and the Safety Guardrail still removes the result line from an incomplete review.
- Step 5: run `cleanup-pr.sh <fetch dir>` only (it accepts `review-pr-local.*`). There is no worktree to remove.

## Prerequisites

- GitHub CLI (`gh`) installed and authenticated: `gh auth status`
- Repository access to the PR
- The review agents (`fe-combined-reviewer`, `fe-code-reviewer`, `fe-logic-reviewer`, `fe-test-analyzer`, `fe-simplifier`, `fe-architecture-reviewer`, `fe-impact-analyzer`). They live in `agents/` of this skill's repo and `install.sh` installs them to `.claude/agents/` (`~/.claude/agents/` with `--global`). Without them the named agents do not exist; install again or copy them there.

## Optional features (degrade gracefully)

Backend contract check (`../Degreed`, `../degreed-coach-builder`, override with `REVIEW_BACKEND_REPOS`), Jira lookup, and CI-bot dedupe are best effort. If one is unavailable, continue and add an explicit line to the review: `Not verified: <what> (<why>)` (contract: `contract not verified: <reason>`). Never block on them, never guess a contract.

API contract check: when the diff adds/changes an HTTP call, GraphQL query, or `*.model.ts`, fe-impact-analyzer follows `references/contract-check.md` (uses `scripts/find-endpoint.sh`, max 3 endpoints).

## Execution (Automatic - No User Input Required)

### Step 0: Fetch once, then triage

**Reference: `references/routing-and-budgets.md`**

1. Parse the PR URL into `OWNER`, `REPO`, `PR_NUMBER`.
2. Run `<skill dir>/scripts/fetch-pr.sh <PR_NUMBER> [--repo OWNER/REPO]` ONCE. It prints a temp dir (the fetch dir) holding `pr.diff`, `files.txt`, `meta.json`, `checks.txt`, and `head/<path>` (full changed files at the PR head). No other step calls `gh` for PR content; agents never do. Then, still inside the repo's checkout, run `<skill dir>/scripts/pr-worktree.sh create <PR_NUMBER>`: it prints the worktree dir, then the head sha. That worktree is the PR-pinned code that every "local checkout" read and code search uses (pass it to agents as `Checkout:`); the user's own checkout is never touched. If it fails, continue with the fetch dir only and add `Not verified: PR-pinned code search (<reason>)`. Then run `<skill dir>/scripts/review-scan.sh <fetch dir> <worktree dir>` as its own Bash call (omit the worktree dir if none): it writes `<fetch dir>/scan.txt`, deterministic leads on the added lines for reuse of existing shared code, constants, long methods, big files the PR makes bigger (`GROW?`: what the file does and what the added lines do), services that mix HTTP, state and UI or subscribe themselves (`SERVICE?`), code placement (what belongs in a util, model, constants file or shared lib), stacked `[class.x]` bindings (`CLASSBIND?`), second entry points and caller-chosen flags (`PARALLEL?`, `FLAGARG?`), added comment lines and comments that narrate the work (`COMMENT?`), names that break passes.md Naming (`NAME?`) and security, which the agents confirm. If it fails, continue and add `Not verified: reuse/constants scan`.
2b. Once the worktree exists, run `<skill dir>/scripts/digest.sh <fetch dir> --root <worktree dir>` ONCE (no model). It writes `digest.txt` (per changed file: the symbols the diff touches and who uses each, searched once for everyone) and `diffs/<file>.diff` (one diff per changed file). Agents read `digest.txt` first and the `diffs/` file of the files they review instead of the whole `pr.diff`; they must not search for callers the digest already lists.
2c. Once the worktree exists, run `<skill dir>/scripts/standards.sh <fetch dir> <worktree dir>` as its own Bash call: it writes `<fetch dir>/standards.txt`, the repo's OWN written standards that apply to the changed files (`kb/repo-instructions/standards/*.md`, `INDEX.md`, `SOURCE-MAP.md`, root `CLAUDE.md`, read from the PR-pinned worktree). Agents read the standards listed for their passes before judging and cite them (`Source: kb/repo-instructions/standards/<file>.md:<line>`); where the repo standard and this skill's `passes.md` disagree, the repo standard wins and the finding says so. If it prints `NONE`, continue and add `Not verified: repo standards (not found)`.
3. Read `meta.json` for additions, deletions, files. Run `<skill dir>/scripts/triage.sh --additions <N> --deletions <N> --files <N>` with the changed paths (`files.txt`) on stdin. Add `--json` to parse it.
4. Print the plan at the top of the review. First line `FULL:` means fail open: run all agents and state the reason. If triage errors or a script is missing, fail open.
5. `huge` size: chunked review. Run `<skill dir>/scripts/split-pr.sh <fetch dir>` and follow `references/chunked-review.md` (Steps 1-3 run per review unit with each unit's own plan; then a cross-unit pass and one PR-level simplifier pass on the files `split-pr.sh` lists, one consolidation/verification, ONE posted review). Only if split-pr.sh exits 3 (>12 code units) ask the author to split (unless the prompt says the requester confirmed the PR cannot be split: then review all units), and in that stop end your final answer with the single line `DEX_VERDICT: skip` (no review was done; the harness uses it to tell a deliberate stop from a shortcut).
6. Read `checks.txt` and report failing checks first. It lists ONLY failing checks, so an empty file means no check is failing (say "CI: no failing checks"). Add `Not verified: CI status` only if `checks.txt` is missing or fetch-pr.sh reported an error. When it lists failing checks, run `<skill dir>/scripts/ci-failures.sh <fetch dir>` as its own Bash call: it reads each GitHub Actions failed-step log and writes `<fetch dir>/ci-failures.txt` with the failing spec (marked `IN-PR` when this PR changes it), the failing test, the assertion excerpt, any TS/Angular/lint error, and whether the run is for the PR head or a stale commit. The review's CI line states the cause, never "red" alone. A check outside GitHub Actions (for example Azure) is `Not verified: CI cause (<check>: not readable here)`. Never write "green" or "no failing checks" while `checks.txt` lists a failing check.

### Step 1: Understand and review history (skip for tiny PRs; degrade gracefully)

1. Read the PR body and the linked ticket if reachable. Write 5 lines: intent, acceptance criteria, risky areas. If the ticket is unreachable, say `Not verified: ticket`. Also list the PR's **claims**: each concrete behaviour the body or ticket says is delivered ("restores Copy and thumbs-down", "Stopped shows when stop is pressed"), one line each. Every claim is checked against the code at the head (the control is bound, the branch renders, the spec fails without the change); a claim the code does not deliver is a finding under the "unmet PR promise" rule in `references/decision-rules.md`, even when it is only Medium.
2. Prior reviews: `gh api repos/<OWNER>/<REPO>/pulls/<PR_NUMBER>/reviews`. Map prior issues to FIXED / STILL OPEN / PARTIALLY FIXED and summarize for the agents.

### Step 2: Run Agents

**Reference: `agents/<name>.md`** (each agent's role prompt, installed to the agents directory by `install.sh`), **`references/agent-prompts.md`** (the budget preamble and the agent index), **`references/passes.md`** (passes, ownership, severity, rule vs suggestion).

**The orchestrator never reviews the code in place of the agents, whatever the PR size.** Every PR whose plan lists agents runs exactly those agents; a plan with `none` (config/docs only) gets the orchestrator's correctness skim. A typical or larger PR is never reviewed by the orchestrator alone: measured on #4720, a run that skipped the agents cost 30 US cents and approved with 0 findings, while the agent run cost 1.83 US dollars and found 2 Medium issues (a focus-loss accessibility bug and an uncovered test hand-over).

Launch ONLY the agents the plan selects, in parallel in one message (all specialists on fail open). Launch every agent with `run_in_background: false`: each call then returns that agent's findings, so there is nothing to wait for. Never poll or wait with `ScheduleWakeup`, `sleep` or status-only turns; every extra turn re-reads the whole context (a large PR once spent 9 idle turns this way).

- Tiny PR (<100 added lines, <=5 files): ONE `fe-combined-reviewer` (plus `fe-impact-analyzer` only when routed). It reads only the passes.md sections for the plan's Passes.
- Larger PR: specialists.

| Agent | Focus |
|---|---|
| fe-combined-reviewer | all selected passes in one agent (tiny PRs) |
| fe-code-reviewer | Angular patterns, TypeScript, styling, security, i18n |
| fe-logic-reviewer | logic, edge cases, memory leaks, signals |
| fe-test-analyzer | test quality, Jest/Spectator |
| fe-simplifier | simplification (suggestions only; skipped on deletion-heavy PRs) |
| fe-architecture-reviewer | architecture, WCAG 2.2 AA, Apollo, Nx |
| fe-impact-analyzer | regression, blast radius, usage validation |

Each agent already carries its own role prompt (its agent file), so give every agent the "Budget preamble" from `agent-prompts.md`, the review-history summary and this brief (fill the braces; budgets per the plan: tiny ~10/6, typical ~20/8, large ~30/10). Do not paste the diff. fe-impact-analyzer also runs the capped reuse/precedent/sibling search defined in its agent file.

ORCHESTRATOR BRIEF TEMPLATE:

```
Fetch dir: {path}
Checkout: {worktree path, or "none"}
Scan: {fetch dir}/scan.txt (leads for your files; confirm each by opening the cited line and the existing code; never a finding on its own)
Standards: {fetch dir}/standards.txt (the repo's own written standards for these files: read the ones for your passes in the Checkout before judging, cite them; omit the line when standards.txt says NONE)
CI failures: {the ci-failures.txt lines that name a spec in your files, so the test agent explains them; omit the line when there are none}
Triage plan: {plan line}
PR claims: {the claims list from Step 1; for each, open the code that delivers it and say DELIVERED or NOT DELIVERED with the line; fe-logic-reviewer and fe-test-analyzer always get it, the others when a claim touches their files}
Naming: {fe-code-reviewer, and fe-combined-reviewer when it runs Quality, always: "NAMING AND COMMENTS ARE MANDATORY AND YOURS: confirm every NAME? and COMMENT? lead, check every other name the diff declares against passes.md Naming rules 1-7 and every gate name an added line reads, and file one Medium finding per file listing each `old` → `new` (plus one per misleading gate name) and one per file for comments (narration at any count)"; fe-simplifier: "do not file naming findings; end with a `Naming candidates:` line"; the others omit this line}
Gate removals: {only when the diff removes or loosens a condition around some UI: fe-logic-reviewer and fe-architecture-reviewer get "for every render branch that now reaches it, state what the row exposes to a screen reader (speaker, text, status), including failed, stopped, empty and not-yet-loaded rows"; others omit}
Your passes: {passes}
Skip: {Logic, only when the plan's Brief line says so (fe-logic-reviewer also runs); otherwise omit this line}
Budget: {N} successful tool calls (failed calls do not count), max {M} findings.
From references/passes.md read only the sections for your Passes plus Review method and Placement (not the whole file); you also read standards.txt and the repo standards it lists for YOUR passes (see the budget preamble for the priority order when the budget runs short). End your report with `Opened:`, `Standards read:` and, for Quality, Angular and impact passes, `Reuse checked:`.
Self-check: before you end, run `{skill dir}/scripts/check-report.sh {fetch dir} --agent {agent name} --passes "{passes}"` with your report's `Opened:`, `Standards read:` and `Reuse checked:` lines on stdin (a quoted heredoc). Read what it lists, run it once more, and end your report with its last line.
Cite head/<path> line numbers from a Read or `grep -n` of that file, never an offset into pr.diff; say "local checkout" for lines taken from the local checkout.
Read-only.
```

"No findings" is a valid result for any agent; never ask an agent to find something. But a result is only valid if the agent really read the code. Check every report with `<skill dir>/scripts/check-report.sh <fetch dir> --agent <name> --passes "<its passes>"`, its `Opened:`, `Standards read:` and `Reuse checked:` lines on stdin (one Bash call per agent, a quoted heredoc with literal paths). Exit 0 prints `check-report: PASS`. Exit 2 prints the MISSING lines and a `FOLLOW-UP:` message: send that message as the agent's ONE follow-up (SendMessage), then check the new report the same way. The script applies the rules below; they stay here for what it cannot see (a claim about a standard without its line). Check each report's `Opened:` line against the changed non-spec files it was given; diffs and `grep -n` results do not count as opened (in a dry run on PR #4991, three of six agents listed only diffs and greps and judged the files from them). If files are missing, send that agent ONE follow-up (SendMessage) naming the files to open and re-report; do not launch a new agent. If it still did not open them, list those files under `Not verified` as `not completed` for that agent's passes. Check the same way for a `Standards read:` line (the repo standards from standards.txt for its passes): a report without it, or that read fewer files than standards.txt lists for its passes, gets ONE follow-up naming the standards to read, and its citations are only trusted after that. If it still did not read them, add `Not verified: repo standards not read by <agent>` (this wording, not "not completed": the review stays complete). Reports that claim a standard says something without citing its line are not trusted; re-check the line yourself.

Deadline: at target time +50%, stop stragglers with TaskStop, mark their area "not completed", and post comment-only (no decision).

For `--deep` mode, see `references/deep-mode.md`. For `huge` PRs, see `references/chunked-review.md` (deep mode is not combined with chunking; chunked uses the standard agents per unit).

### Step 3: Verify and Filter

**Reference: `references/decision-rules.md`**

1. Verify EVERY citation, all severities, in one Bash call: `<skill dir>/scripts/verify-citations.sh --added <fetch dir> 'path:line=token' ...` with a literal path and one quoted argument per finding. `token` is a code identifier the finding relies on, so a line that exists but is about something else fails. A reuse finding cites two locations (the new code and the existing util); verify both. Act on each result: `OK` keep; `CONTEXT` means the cited line is unchanged context this PR did not add, so the finding is out of scope: drop it, re-cite the added line the problem lives on, or keep it only when the diff makes that line wrong and the finding says so (agents often report pre-existing lines as PR findings); `MISMATCH` or `BAD` find the real line with `<skill dir>/scripts/verify-citations.sh --find <fetch dir> <path> <token>` and re-check, or drop the finding; `UNVERIFIABLE` or `UNCHECKED` post only if labelled "local checkout" with a line you opened, else drop it and add one line to `Not verified`. A finding whose line was never opened is never posted, and no finding says it was not re-opened (a real review posted `quiz.service.spec.ts:580` for a 76-line file: a diff offset).
1b. Run what an `UNRUN` finding names before posting it (any finding that a spec passes without the change or tests the wrong setup is `UNRUN`, labelled or not). In the worktree, link the user's `node_modules` (`ln -s <checkout>/node_modules <worktree>/node_modules`; remove the link before cleanup), run only the named tests (`npx jest -c <project jest config> <spec> -t "<name>"`, in the background), then apply the agent's mutation to the code under test, run again and restore it with `git checkout -- <file>`. Tests that fail under the mutation do test the behaviour: drop the finding and say so in the Dropped table. Tests that still pass: keep it and quote the run. No `node_modules` or the run fails to start: post it under Suggestions as a question ("please confirm these tests fail when ..."), never as a Rule, and add `Not verified: spec run (<reason>)`.
2. Prior-review items and agent claims you repeat are re-derived from the head code now, not copied: state only the behaviour you confirmed (a prior review said declined removals also drop adds and changes; the code showed they do not).
3. MERGE findings with the same file:line (or the same root cause) into one; keep the domain owner's version (`passes.md` ownership table). **Naming:** when several agents propose different replacement names for the same variable, the orchestrator picks ONE (the one that names what the conditions mean, matching the neighbours' style) and posts a single finding; a naming concern raised by any agent but not filed by the Quality owner is filed by the orchestrator after opening the name's declaration and its uses. Drop findings outside the reporter's owned domain.
4. Apply the probability x impact filter. Drop theoretical issues.
5. Split by kind (`passes.md`): rules are posted; suggestions go in a separate Suggestions section, max 3. A Medium or Low "suggestion-level" item in Things to address is not allowed: it is a rule or it goes to Suggestions. **Exception that is never a suggestion:** a `CLASSBIND?` lead that holds (stacked `[class.x]` bindings repeating one condition) a `COMMENT?` lead that holds (any comment that narrates the work, or 3 or more added comments that restate the code) a `NAME?` lead or other name that breaks passes.md Naming, and a `PARALLEL?` or `FLAGARG?` lead that holds (passes.md One entry point: a second method for the same job, a wrapper that picks its argument, a mode flag the method could read itself, or a copy the fix left behind) are mandatory-fix Medium Rules, posted under Things to address, one finding per file listing every spot (comments: up to 5 cites; names: up to 8 `old` → `new`; then "N more"); never move them to Suggestions, never drop them for the 3-suggestion cap, and never cite fewer spots than the scan listed without saying why.
6. Assign each finding to a category: Architecture & Quality, Logic, Angular, Tests, Accessibility, Apollo & Styling, Security & Performance, Contract. Include only categories the plan covers.
7. Compute statuses (`decision-rules.md` Decision, which wins if this line and it ever differ): a category is `🔴 Fail` with at least one Critical/High finding after the filter, or with a verified mandatory-fix finding (stacked class bindings fail Apollo & Styling; restating or narrating comments and names that break passes.md Naming fail Architecture & Quality), else `🟢 Pass`. Other Medium/Low findings never fail a category.

### Step 4: Post Review

**Reference: `references/review-template.md`** (structure), **`references/decision-rules.md`** (severity triggers).

Post ONE organized review (also for chunked PRs): plan, review-units line (chunked only) and CI line, prior-issue status, Scoreboard (`| Category | Status | To address |`), Things to address (Critical/High first, grouped by category, severity labels, Fix lines), Suggestions, `Not verified`, then the final line `**Review result:** Approved` (no category failed) or `**Review result:** Changes requested` (at least one failed). No findings: all Pass, Approved.

Write the review to `<fetch dir>/review.md` with the **Write tool** (the fetch dir from Step 0, so it needs no other writable location). Never create it with Bash (`cat > file <<EOF`, `echo >`, `tee`): a `D=...` prefix plus a heredoc redirect was refused in a restricted run, so the review was never written or posted.

Lint it before posting, as its own Bash call with literal paths: `<skill dir>/scripts/lint-review.sh <fetch dir>/review.md --fetch-dir <fetch dir>`. It checks the structure, that the result line matches the Scoreboard, that an incomplete review has no result line, that no finding admits an unverified line, that every cited line exists at the PR head, that the CI line never says "green" while checks are failing, and that a failing spec this PR changes is named. Fix every `FAIL` in `review.md` and lint again (`WARN` is for your judgement; a missing line number is fine only for a file-level finding). A `WARN R11` is a cited line the PR did not add (see Step 3.1). A `WARN R12` means the PR head moved since the fetch: do not post as is. Run `fetch-pr.sh` again, re-run `review-scan.sh` on the new head, re-check every finding that cites a file the new commits changed (drop the fixed ones, update the lines), say in the Summary which earlier items are now fixed, and lint again. Never post a review that fails lint. Then post from it:

```bash
gh pr review <PR_NUMBER> --repo <OWNER/REPO> --approve --body-file <fetch dir>/review.md          # Approved
gh pr review <PR_NUMBER> --repo <OWNER/REPO> --request-changes --body-file <fetch dir>/review.md  # Changes requested
gh pr review <PR_NUMBER> --repo <OWNER/REPO> --comment --body-file <fetch dir>/review.md          # incomplete only
```

Run each command above as its own Bash call with literal absolute paths: no `VAR=...` prefixes, no pipes (`| tail`), no `;` or `&&` chains, no `$(...)`. Restricted runs match a command by its first words and refuse a compound command as a whole; a chained post-and-cleanup command was refused once and the review was never posted.

Agents are read-only and never call `gh`; only the orchestrator decides and posts. If the PR body says it must be held/paired with another change, add a "Before merge" note; the result rule is unchanged.

Deep mode: `TeamDelete` after posting.

### Step 5: Clean up

After posting (also after a comment-only post from the Safety Guardrail, and when the review ends without posting), remove the fetch dir and the worktree:

```bash
<skill dir>/scripts/cleanup-pr.sh <fetch dir>
<skill dir>/scripts/pr-worktree.sh cleanup <worktree dir>    # skip if no worktree was created
```

Run them as two separate Bash calls with literal paths (same rule as Step 4). Each script deletes only its own folder (`review-pr-<number>.*` or `review-pr-local.*`, and `review-wt-<number>.*`) directly inside the temp dir and refuses anything else. If one errors, say so in one line; never retry with a broader `rm`.

## Safety Guardrail

If `gh` commands fail, the diff is incomplete, any planned agent was not run, or agents error or time out: post comment-only (`--comment`) with the findings so far and a `Not verified` line listing the areas `not completed`. Never approve or request changes on an incomplete review.

Cost is never a reason to skip a planned agent or a review unit. Cost control is the plan's tiering (triage, the tiny combined reviewer, the chunked lean tier), already applied by `triage.sh` and `split-pr.sh`. If you run fewer agents than the plan lists for any reason, that area is `not completed`, the review is comment-only, and there is no result line. A real review of an 83-file PR skipped its per-unit agents to save tokens and still posted `Approved`; that is the failure this rule prevents.

## When NOT to Use

- Backend PRs (Angular/TypeScript only)
- Documentation-only PRs
- Generated code (schema files, lock files)

## Related Skills

- `/dgx-test-runner` - Run tests for changed files
- `/simplify` - Apply simplification suggestions
- `/dgx-a11y-warn` - Deep accessibility analysis
