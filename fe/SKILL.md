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
  version: "2.13"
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

Backend contract check (`../Degreed`, `../degreed-coach-builder`, `../degreed-assistant` (the Maestro chat server), override with `REVIEW_BACKEND_REPOS`), Jira lookup, and CI-bot dedupe are best effort when the repo or service is not reachable. A repo that is on disk is not optional: when Step 1b says the change crosses into it, read it (see `Other repos:` in the brief). If one is unavailable, continue and add an explicit line to the review: `Not verified: <what> (<why>)` (contract: `contract not verified: <reason>`). Never block on them, never guess a contract.

API contract check: when the diff adds/changes an HTTP call, GraphQL query, or `*.model.ts`, fe-impact-analyzer follows `references/contract-check.md` (uses `scripts/find-endpoint.sh`, max 3 endpoints).

## Execution (Automatic - No User Input Required)

### Step 0: Fetch once, then triage

**Reference: `references/routing-and-budgets.md`**

1. Parse the PR URL into `OWNER`, `REPO`, `PR_NUMBER`.
2. Run `<skill dir>/scripts/fetch-pr.sh <PR_NUMBER> [--repo OWNER/REPO]` ONCE. It prints a temp dir (the fetch dir) holding `pr.diff`, `files.txt`, `meta.json`, `checks.txt`, and `head/<path>` (full changed files at the PR head). No other step calls `gh` for PR content; agents never do. Then, still inside the repo's checkout, run `<skill dir>/scripts/pr-worktree.sh create <PR_NUMBER>`: it prints the worktree dir, then the head sha. That worktree is the PR-pinned code that every "local checkout" read and code search uses (pass it to agents as `Checkout:`); the user's own checkout is never touched. If it fails, continue with the fetch dir only and add `Not verified: PR-pinned code search (<reason>)`. Then run `<skill dir>/scripts/review-scan.sh <fetch dir> <worktree dir>` as its own Bash call (omit the worktree dir if none): it writes `<fetch dir>/scan.txt`, deterministic leads on the added lines for reuse of existing shared code, constants, long methods, big files the PR makes bigger (`GROW?`: what the file does and what the added lines do), services that mix HTTP, state and UI or subscribe themselves (`SERVICE?`), code placement (what belongs in a util, model, constants file or shared lib), stacked `[class.x]` bindings (`CLASSBIND?`), second entry points and caller-chosen flags (`PARALLEL?`, `FLAGARG?`), added comment lines and comments that narrate the work (`COMMENT?`), names that break passes.md Naming (`NAME?`) and security, which the agents confirm. If it fails, continue and add `Not verified: reuse/constants scan`.
2b. Once the worktree exists, run `<skill dir>/scripts/digest.sh <fetch dir> --root <worktree dir>` ONCE (no model). It writes `digest.txt` (per changed file: the symbols the diff touches and who uses each, searched once for everyone) and `diffs/<file>.diff` (one diff per changed file). Agents read `digest.txt` first and the `diffs/` file of the files they review instead of the whole `pr.diff`; they must not search for callers the digest already lists.
2c. Once the worktree exists, run `<skill dir>/scripts/standards.sh <fetch dir> <worktree dir>` as its own Bash call: it writes `<fetch dir>/standards.txt`, the repo's OWN written standards that apply to the changed files (`kb/repo-instructions/standards/*.md`, `INDEX.md`, `SOURCE-MAP.md`, root `CLAUDE.md`, read from the PR-pinned worktree). Agents read the standards listed for their passes before judging and cite them (`Source: kb/repo-instructions/standards/<file>.md:<line>`); where the repo standard and this skill's `passes.md` disagree, the repo standard wins and the finding says so. If it prints `NONE`, continue and add `Not verified: repo standards (not found)`.
2d. Run `<skill dir>/scripts/risk-tier.sh <fetch dir> --stack fe` as its own Bash call. It prints and writes `<fetch dir>/risk.txt`: `RISK high|medium|low`, the rules that fired (`WHY`), and `APPROVE allowed|human`. The tier decides **who may approve**, not how deep the review goes (every tier gets the full review). This skill approves `low` and `medium`. For `high`, a clean review ends `Ready for human approval` and is posted as a comment, because GitHub counts this skill's approval as the person's own. Print the `RISK` and `WHY` lines as the review's `**Risk:**` line. Raise it to at least `medium` when Step 1b says the change crosses a repo (the script cannot see that; on 2026-12-09 PR #4949 rated `low` but changed which files the chat server receives, and the server drops files over its 5 MB and 3-file limits without telling the user). You may also raise it for a design finding or shared state the script did not see. Never lower it. When you raise it, write the new tier and the reason on the `**Risk:**` line and in `risk.txt` (Write tool).
3. Run `<skill dir>/scripts/triage.sh --fetch-dir <fetch dir>` as its own Bash call. It reads the counts from `meta.json` and the paths from `files.txt` itself. Add `--json` to parse it. Never pipe paths or copy counts by hand: on 2026-12-09 every review got no file list that way and fell to FULL.
4. Print the plan at the top of the review. First line `FULL:` means fail open: run all agents and state the reason. If triage errors or a script is missing, fail open.
5. `huge` size: chunked review. Run `<skill dir>/scripts/split-pr.sh <fetch dir>` and follow `references/chunked-review.md` (Steps 1-3 run per review unit with each unit's own plan; then a cross-unit pass and one PR-level simplifier pass on the files `split-pr.sh` lists, one consolidation/verification, ONE posted review). Only if split-pr.sh exits 3 (>12 code units) ask the author to split (unless the prompt says the requester confirmed the PR cannot be split: then review all units), and in that stop end your final answer with the single line `DEX_VERDICT: skip` (no review was done; the harness uses it to tell a deliberate stop from a shortcut).
6. Read `checks.txt` and report failing checks first. It lists ONLY failing checks, so an empty file means no check is failing (say "CI: no failing checks"). Add `Not verified: CI status` only if `checks.txt` is missing or fetch-pr.sh reported an error. When it lists failing checks, run `<skill dir>/scripts/ci-failures.sh <fetch dir>` as its own Bash call: it reads each GitHub Actions failed-step log and writes `<fetch dir>/ci-failures.txt` with the failing spec (marked `IN-PR` when this PR changes it), the failing test, the assertion excerpt, any TS/Angular/lint error, and whether the run is for the PR head or a stale commit. The review's CI line states the cause, never "red" alone. A check outside GitHub Actions (for example Azure) is `Not verified: CI cause (<check>: not readable here)`. Never write "green" or "no failing checks" while `checks.txt` lists a failing check.

### Step 1: Understand and review history (skip for tiny PRs; degrade gracefully)

1. Read the PR body and the linked ticket if reachable. Write 5 lines: intent, acceptance criteria, risky areas. If the ticket is unreachable, say `Not verified: ticket`. Also list the PR's **claims**: each concrete behaviour the body or ticket says is delivered ("restores Copy and thumbs-down", "Stopped shows when stop is pressed"), one line each. Every claim is checked against the code at the head (the control is bound, the branch renders, the spec fails without the change); a claim the code does not deliver is a finding under the "unmet PR promise" rule in `references/decision-rules.md`, even when it is only Medium.
1b. **Intent and design, before any rule (also for tiny PRs with logic).** A human reviewer asks these first. A wrong answer here outranks every style finding. Write the answers in 3-6 lines and pass them to fe-logic-reviewer and fe-architecture-reviewer (or fe-combined-reviewer) as `Design brief:`.
   - **Problem:** what the user saw that was wrong, in one sentence. Does the change fix that at its cause, or only where it shows?
   - **Layer:** is this the layer that owns the fact? Check whether the backend or another service already decides it: read the paired backend PR when the body links one. Rebuilding a backend decision on the front end is a design finding.
   - **Size:** is the size in proportion to the problem? Name the simpler shape if one exists. For example, on 2026-12-09 PR #4972 added about 280 production lines to show a backend-known state.
   - **Paths:** what did the change remove or reroute (a button, a link, a branch)? For each user state, is there still a way to reach what the removed piece gave? Do this state by state.
   - **Shared state:** if the change adds or changes shared state (a service signal, a store, a map keyed by id), name it. Hand fe-logic-reviewer the trace in the brief below.
   - **Other repos:** does it send a payload, a protocol constant or copy that an agent or backend reads, or remove a control that backend prompts or docs name? Then the cross-repo check below is required.
2. Prior reviews: `gh api repos/<OWNER>/<REPO>/pulls/<PR_NUMBER>/reviews`. Map prior issues to FIXED / STILL OPEN / PARTIALLY FIXED and summarize for the agents. A review is **this skill's** when its body has the footer `(review-prs skill)` or a `### Scoreboard` table; any other review is **a person's**, even from the same account (people post through the account the skill uses). Note this skill's latest review: its `id`, `state` and `commit_id`. Then decide the scope, first match wins:
   - **Stop, post nothing:** the head is the commit this skill last reviewed. Say why in the final answer. Re-reviewing what was already reviewed only adds rounds. A person's approval does NOT stop the review: review anyway (delta or full, per the rules below) and post as usual.
   - **Delta re-review:** this skill reviewed an earlier commit of this PR. Review `git diff <last reviewed commit>..<head>` and the STILL OPEN items. Run triage on the delta's files only (write them to a second fetch dir's `files.txt`, or pass the paths to `triage.sh`). New findings on code the last round already passed are posted only when they are Critical or High, or the delta changes that code. This stops one round's fix from becoming the next round's new style finding: on 2026-12-09 one PR took 6 rounds.
   - **Full review:** otherwise.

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
Standards to read FIRST: {the paths `<skill dir>/scripts/check-report.sh <fetch dir> --required --passes "<this agent's passes>"` printed, comma-separated} (the repo's own written standards for your passes: open each in the Checkout before you read the diff, list them on `Standards read:`, cite them; omit the line when the command prints nothing). On 2026-12-10 two agents skipped these until check-report sent them back, which cost a follow-up turn each.
CI failures: {the ci-failures.txt lines that name a spec in your files, so the test agent explains them; omit the line when there are none}
Triage plan: {plan line}
PR claims: {the claims list from Step 1; for each, open the code that delivers it and say DELIVERED or NOT DELIVERED with the line; fe-logic-reviewer and fe-test-analyzer always get it, the others when a claim touches their files}
Naming: {fe-code-reviewer, and fe-combined-reviewer when it runs Quality, always: "NAMING AND COMMENTS ARE MANDATORY AND YOURS: confirm every NAME? and COMMENT? lead, check every other name the diff declares against passes.md Naming rules 1-7 and every gate name an added line reads, and file one Medium finding per file listing each `old` → `new` (plus one per misleading gate name) and one per file for comments (narration at any count)"; fe-simplifier: "do not file naming findings; end with a `Naming candidates:` line"; the others omit this line}
Design brief: {the Step 1b lines; fe-logic-reviewer, fe-architecture-reviewer and fe-combined-reviewer get it, the others omit it. Ask them to confirm or refute each line with code, and to raise a design finding when the layer or size is wrong}
Trace: {only when Step 1b names shared state; fe-logic-reviewer (or fe-combined-reviewer) gets: "Name every writer and every reader of <state>, including features that are not in this PR. Then walk one user action across two features that meet on it, for example card A answered while proposal B is shown, or a new item arriving after a decision. Report the outcome of each step. A state that is wrong after such a step is a Logic finding, High when it brings back the bug the PR fixes"}
Other repos: {only when Step 1b says the change crosses a repo: fe-impact-analyzer gets "Read the consumer in the other repo at its latest default branch (`git -C <repo> fetch -q origin` then `git -C <repo> show origin/<default>:<path>`; repos from REVIEW_BACKEND_REPOS). Confirm what it accepts or reads: fields, enums, limits, counts, sizes, the exact strings or protocol constants it acts on, and any copy that names a control this PR removes. Report each mismatch with both sides cited". Not verified is allowed only when the repo is not on disk or cannot be fetched, never because it is "not in this run"}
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

A report that still fails `check-report.sh` after its one follow-up does not make the review incomplete by itself. Open the files its `Opened:` line misses, re-check each of its findings against the code, and write `Not verified: <agent> report check (<what was missing>); its findings were re-checked by the orchestrator`. The area is `not completed` only when you could not re-check them. On 2026-12-09 two reviews went comment-only, with no decision, only because an agent's `Opened:` line listed files in the wrong form.

For `--deep` mode, see `references/deep-mode.md`. For `huge` PRs, see `references/chunked-review.md` (deep mode is not combined with chunking; chunked uses the standard agents per unit).

### Step 3: Verify and Filter

**Reference: `references/decision-rules.md`**

1. Verify EVERY citation, all severities, in one Bash call: `<skill dir>/scripts/verify-citations.sh --added <fetch dir> 'path:line=token' ...` with a literal path and one quoted argument per finding. `token` is a code identifier the finding relies on, so a line that exists but is about something else fails. A reuse finding cites two locations (the new code and the existing util); verify both. Act on each result: `OK` keep; `CONTEXT` means the cited line is unchanged context this PR did not add, so the finding is out of scope: drop it, re-cite the added line the problem lives on, or keep it only when the diff makes that line wrong and the finding says so (agents often report pre-existing lines as PR findings); `MISMATCH` or `BAD` find the real line with `<skill dir>/scripts/verify-citations.sh --find <fetch dir> <path> <token>` and re-check, or drop the finding; `UNVERIFIABLE` or `UNCHECKED` post only if labelled "local checkout" with a line you opened, else drop it and add one line to `Not verified`. A finding whose line was never opened is never posted, and no finding says it was not re-opened (a real review posted `quiz.service.spec.ts:580` for a 76-line file: a diff offset).
1b. Run what an `UNRUN` finding names before posting it (any finding that a spec passes without the change or tests the wrong setup is `UNRUN`, labelled or not). In the worktree, link the user's `node_modules` (`ln -s <checkout>/node_modules <worktree>/node_modules`; remove the link before cleanup), run only the named tests (`npx jest -c <project jest config> <spec> -t "<name>"`, in the background), then apply the agent's mutation to the code under test, run again and restore it with `git checkout -- <file>`. Tests that fail under the mutation do test the behaviour: drop the finding and say so in the Dropped table. Tests that still pass: keep it and quote the run. No `node_modules` or the run fails to start: post it under Suggestions as a question ("please confirm these tests fail when ..."), never as a Rule, and add `Not verified: spec run (<reason>)`.
2. Prior-review items and agent claims you repeat are re-derived from the head code now, not copied: state only the behaviour you confirmed (a prior review said declined removals also drop adds and changes; the code showed they do not).
3. MERGE findings with the same file:line (or the same root cause) into one; keep the domain owner's version (`passes.md` ownership table). **Naming:** when several agents propose different replacement names for the same variable, the orchestrator picks ONE (the one that names what the conditions mean, matching the neighbours' style) and posts a single finding; a naming concern raised by any agent but not filed by the Quality owner is filed by the orchestrator after opening the name's declaration and its uses. Drop findings outside the reporter's owned domain.
4. Apply the probability x impact filter. Drop theoretical issues.
5. Split by kind (`passes.md`): rules are posted; suggestions go in a separate Suggestions section, max 3. A Medium or Low "suggestion-level" item in Things to address is not allowed: it is a rule or it goes to Suggestions. **Exception that is never a suggestion:** a `CLASSBIND?` lead that holds (stacked `[class.x]` bindings repeating one condition) a `COMMENT?` lead that holds (any comment that narrates the work, or 3 or more added comments that restate the code) a `NAME?` lead or other name that breaks passes.md Naming, and a `PARALLEL?` or `FLAGARG?` lead that holds (passes.md One entry point: a second method for the same job, a wrapper that picks its argument, a mode flag the method could read itself, or a copy the fix left behind) are `fix before merge` Medium Rules (they never block the result on their own), posted under Things to address, one finding per file listing every spot (comments: up to 5 cites; names: up to 8 `old` → `new`; then "N more"); never move them to Suggestions, never drop them for the 3-suggestion cap, and never cite fewer spots than the scan listed without saying why.
6. Assign each finding to a category: Architecture & Quality, Logic, Angular, Tests, Accessibility, Apollo & Styling, Security & Performance, Contract. Include only categories the plan covers.
7. Compute statuses (`decision-rules.md` Decision, which wins if this line and it ever differ): a category is `🔴 Fail` with at least one Critical/High finding after the filter, or a verified unmet PR promise, or a One entry point copy that decides differently. Otherwise it is `🟢 Pass`. Readability rules (class bindings, comments, naming) and other Medium/Low findings never fail a category.
8. Questions: a question whose answer decides whether the change is correct goes under `### Questions before merge` (decision-rules.md), and the result is `Questions open` unless a category failed. Examples: a hint the code does not enforce, a removed path with no replacement, a payload the backend has not agreed. Never turn such a question into a Suggestion and then approve: on 2026-12-09 the Studio route on PR #5111 went from Medium to "confirm with product" and was approved.

### Step 3b: Dismissed findings

Dismissal memory (`<skill dir>/scripts/dismissals.sh`). Before posting, for each remaining Medium/Low finding: write the one-line summary (no line number, at least 20 characters) to `<fetch dir>/dismiss-summary.txt` with the **Write tool** (never a heredoc or an argument: it is PR text, and `$(...)`, backticks or a fake heredoc terminator would run), then run as its own Bash call, with path, category and severity single-quoted (skip the finding if the path contains a single quote):
```bash
<skill dir>/scripts/dismissals.sh check OWNER/REPO '<path>' '<category>' '<medium|low>' < <fetch dir>/dismiss-summary.txt
```
Exit 0 means a person dismissed it earlier: drop it and count it. Exit 2 means the summary was too generic: keep the finding. **Critical and High findings are never checked and never dropped** (any category); severity is part of the match, so a dismissed Medium never hides the same issue at High. When n > 0, add the line `Suppressed <n> previously dismissed finding(s)` just above the footer line, so nothing is silent; it is not a Coverage line and never replaces the Coverage line. When the user says a finding is a false positive or wont-fix, run the same command with `add` instead of `check` (optional `[days]` after the severity; default 30, then it expires); `dismissals.sh list` shows what is stored.

### Step 4: Post Review

**Reference: `references/review-template.md`** (structure), **`references/decision-rules.md`** (severity triggers).

**Coverage line (required).** After the Scoreboard put exactly one line: `Coverage: all <n> selected reviewers ran`, or `Missing coverage: <agent list> (skipped or failed)` when any planned reviewer was skipped, failed or timed out. A missing reviewer never reads as a pass. **If any reviewer is missing, the review is incomplete and can never approve**: post `--comment` with no `**Review result:**` line (no Approved, Ready for human approval or Changes requested) and name the missing reviewers under `Not verified` as `not completed`. `lint-review.sh` enforces this (R15).

Post ONE organized review (also for chunked PRs): plan, review-units line (chunked only) and CI line, prior-issue status, Scoreboard (`| Category | Status | To address |`), Things to address (Critical/High first, grouped by category, severity labels, Fix lines), Questions before merge (only when there are any), Suggestions, `Not verified`, then the final line, first match wins: `**Review result:** Changes requested` (a category failed), `**Review result:** Questions open` (a question decides correctness), `**Review result:** Ready for human approval` (risk is high), `**Review result:** Approved` (risk is low or medium). No findings and low or medium risk: all Pass, Approved.

Write the review to `<fetch dir>/review.md` with the **Write tool** (the fetch dir from Step 0, so it needs no other writable location). Never create it with Bash (`cat > file <<EOF`, `echo >`, `tee`): a `D=...` prefix plus a heredoc redirect was refused in a restricted run, so the review was never written or posted.

Lint it before posting, as its own Bash call with literal paths: `<skill dir>/scripts/lint-review.sh <fetch dir>/review.md --fetch-dir <fetch dir>`. It checks the structure, that the result line matches the Scoreboard, that an incomplete review has no result line, that no finding admits an unverified line, that every cited line exists at the PR head, that the CI line never says "green" while checks are failing, and that a failing spec this PR changes is named. Fix every `FAIL` in `review.md` and lint again (`WARN` is for your judgement; a missing line number is fine only for a file-level finding). A `WARN R11` is a cited line the PR did not add (see Step 3.1). A `WARN R12` means the PR head moved since the fetch: do not post as is. Run `fetch-pr.sh` again, re-run `review-scan.sh` on the new head, re-check every finding that cites a file the new commits changed (drop the fixed ones, update the lines), say in the Summary which earlier items are now fixed, and lint again. Never post a review that fails lint. Then post from it:

```bash
gh pr review <PR_NUMBER> --repo <OWNER/REPO> --approve --body-file <fetch dir>/review.md          # Approved
gh pr review <PR_NUMBER> --repo <OWNER/REPO> --request-changes --body-file <fetch dir>/review.md  # Changes requested
gh pr review <PR_NUMBER> --repo <OWNER/REPO> --comment --body-file <fetch dir>/review.md          # Questions open, Ready for human approval, or incomplete
```

After a `--comment` post, apply the stale-review rule in `decision-rules.md` Decision: when this account's latest earlier review is `CHANGES_REQUESTED` and Step 1.2 found every one of its items FIXED, dismiss it (its own Bash call):

```bash
gh api -X PUT repos/<OWNER>/<REPO>/pulls/<PR_NUMBER>/reviews/<REVIEW_ID>/dismissals -f message="Superseded by the review at <head sha>: the requested changes are fixed." -f event=DISMISS
```

When an item is still open, the earlier request stands: the Summary names that item. Never leave a PR blocked by a request whose items are all fixed: on 2026-12-09 that held two PRs for hours.

Run each command above as its own Bash call with literal absolute paths: no `VAR=...` prefixes, no pipes (`| tail`), no `;` or `&&` chains, no `$(...)`. Restricted runs match a command by its first words and refuse a compound command as a whole; a chained post-and-cleanup command was refused once and the review was never posted.

Agents are read-only and never call `gh`; only the orchestrator decides and posts. If the PR body says it must be held/paired with another change, add a "Before merge" note; the result rule is unchanged.

Deep mode: `TeamDelete` after posting.

### Step 5: Log the run and clean up

First log the run (metadata only, never PR text; it always exits 0 and must never block): `<skill dir>/scripts/review-log.sh --repo <OWNER/REPO> --pr <PR_NUMBER> --stack fe --tier <risk.txt tier> --verdict approve|request_changes|comment|skip --findings <n posted> --agents-run <csv> --agents-skipped <csv> --duration-s <seconds>`. Then:

After posting (also after a comment-only post from the Safety Guardrail, and when the review ends without posting), remove the fetch dir and the worktree:

```bash
<skill dir>/scripts/cleanup-pr.sh <fetch dir>
<skill dir>/scripts/pr-worktree.sh cleanup <worktree dir>    # skip if no worktree was created
```

Run them as two separate Bash calls with literal paths (same rule as Step 4). Each script deletes only its own folder (`review-pr-<number>.*` or `review-pr-local.*`, and `review-wt-<number>.*`) directly inside the temp dir and refuses anything else. If one errors, say so in one line; never retry with a broader `rm`.

## Safety Guardrail

If `gh` commands fail, the diff is incomplete, any planned agent was not run, or agents error or time out (a report that only fails the format check is not one of these; see Step 2): post comment-only (`--comment`) with the findings so far and a `Not verified` line listing the areas `not completed`. Never approve or request changes on an incomplete review.

Cost is never a reason to skip a planned agent or a review unit. Cost control is the plan's tiering (triage, the tiny combined reviewer, the chunked lean tier), already applied by `triage.sh` and `split-pr.sh`. If you run fewer agents than the plan lists for any reason, that area is `not completed`, the review is comment-only, and there is no result line. A real review of an 83-file PR skipped its per-unit agents to save tokens and still posted `Approved`; that is the failure this rule prevents.

## When NOT to Use

- Backend PRs (Angular/TypeScript only)
- Documentation-only PRs
- Generated code (schema files, lock files)

## Related Skills

- `/dgx-test-runner` - Run tests for changed files
- `/simplify` - Apply simplification suggestions
- `/dgx-a11y-warn` - Deep accessibility analysis
