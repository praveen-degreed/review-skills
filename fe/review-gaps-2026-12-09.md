# review-prs (FE): gaps found on 2026-12-09

Five PRs by one author were reviewed by the skill in 23 rounds over one day: fe-workspace #5112, #5111, #5120, #4972 and #4949. Afterwards each PR got one fresh, judgement-led review with no checklist, and that review was checked against the code. This note compares the two.

## Numbers

- 23 review rounds in total, 6 of them on #5112 alone.
- 61 High or Medium items across all rounds. 42 of them (about 70%) were rule items: comments, naming, file length, inline template length.
- 2 PRs (#5112, #4972) were left blocked: a comment-only round did not clear the skill's own earlier request for changes.

## What the fresh reviews found that the skill missed

| PR | Missed by the skill | Why it was missed |
|---|---|---|
| #4972 | **High.** A decision on any card is applied to every proposal on the canvas (`artifacts.service.ts:192`), and an earlier answer with the same signature is skipped (`answered-proposals.ts:43`). An approval of an unrelated card therefore hides a later denial, and the original bug comes back. Any new card also clears every declined answer (`confirmation.component.ts:271`). | The flow was not traced across cards. Five rounds were spent on names and comments. The PR's own "Limits" section was read as an accepted risk, not as a defect. |
| #4972 | Design: about 280 production lines rebuild on the front end a state the backend already decides (Degreed#59145 `EndTurnOnDenial`). | The skill never asks "is this the right layer, and is it proportionate?". |
| #4972 | `DENIAL_REASON` changes what every agent is told on a denial. No behaviour test covers it, and the backend deploy must go out first. | A prompt or protocol constant is treated as a string change. |
| #4949 | The server reads at most 3 attachments of up to 5 MB each (`degreed-assistant backend/dg_maestro/attachments.py:50-53`). The composer allows 10 MB and has no count limit, so newly allowed file types are skipped silently on the server. | The skill marked "server contract: not in this run" although a checkout was on disk. It does not read the other repo. |
| #5111 | The backend prompts still tell users to "open it in Studio from the canvas", a control this PR removes. | No cross-repo check of user-facing copy. |
| #5120 | Multi-choice answers are sent as `join(', ')`, and options and typed text can contain commas. `variant` is missing from the A2UI schema and from the grouped-changes card, so no live path draws the new look yet. | The contract is checked only for HTTP, GraphQL or model files. A payload shape sent to an LLM agent is not counted as a contract. |
| #5112 | The skill's comment rule had the `linkifyCell` JSDoc deleted. That comment recorded the DegreedTable plain-text contract (no markdown parsing). The textarea classes are a no-op, because browsers already wrap a textarea. | The comment rule is applied without asking whether the comment carries a contract. Class-name specs are accepted as proof of layout. |

## Where both agreed

- #5111: a Refiner proposal on a saved experience loses its route to Studio. The skill found this in rounds 1 and 2, then downgraded it to a "product check" suggestion and approved.
- #5111: the no-canvas branch of View is unreachable (the host template guard).
- #5112: the quadratic strip loop (the skill measured it), and `settledMessage`.
- #5120: typed text does not count toward `max`, so the hint shown to the user is wrong.

## Gaps in the skill

1. **Rules crowd out judgement.** About 70% of its blocking items were style rules. A human reviewer first asks what the change is for, whether it is the right layer, and whether it is proportionate. The skill has no pass for that.
2. **No flow tracing across components.** Its agents read hunks and files, but none of them traces one user action end to end through shared state, including two features meeting (card A against proposal B).
3. **It stays inside one repo.** It does not read the server or backend when the change depends on them, even when the checkout exists. "Not verified" becomes an exit, not a task.
4. **A rule can destroy value.** The comment rule deleted a contract comment. Rules need an "unless it records a contract or invariant" guard.
5. **Goalposts move between rounds.** Each round runs every agent again on the whole PR and finds new nits: #5112 took 6 rounds. One round's fix becomes the next round's finding (the inline template moved to `.html`, then later called churn).
6. **It approves while a product question is open.** The Studio route on #5111 went from Medium to "Suggestion: confirm" with Approved. A human would hold or ask.
7. **The process blocks people.**
   - A comment-only round leaves the skill's own earlier request for changes in force.
   - `check-report.sh` makes the whole review comment-only over one agent's `Opened:` line.
   - Triage fails open on every PR ("no file list").
   - A second run kept posting reviews after a person had approved.

## Changes to the skill (all made in v2.12, branch feat/fe-human-judgement, not yet committed)

- Add a first "intent and design" pass: user problem, right layer, size against value, what the backend already knows. Its output leads the review.
- Add a "trace one action" step for stateful changes. Name the shared state, then list every writer and reader, including unrelated features.
- Make cross-repo checks mandatory when the diff touches a payload, a prompt constant or user copy that names a control. Use the local checkout at the latest default-branch commit.
- Rule findings (comments, naming, class bindings) stay Medium and marked "fix before merge", but never block on their own.
- Comment rule: keep a comment that records a contract, invariant or deliberate non-behaviour.
- Re-review only the delta and the open items. Do not raise new style items on code an earlier round already passed.
- Decision: an open product question means `--comment`, not Approved. When posting any review over the skill's own earlier request for changes, either approve, request changes again, or dismiss the earlier review. Never leave it stale.
- A report-format miss in one agent means "Not verified" for that pass, not comment-only for the whole review, when the main reviewer re-checked its findings.
- Fix triage so it receives the file list.
- Do not post when a person has approved after the last skill round.

## Part 2 (all three skills: fe, be, net) - done, not yet committed

Made: `common/scripts/risk-tier.sh` (high, medium or low from paths, diff lines, dependencies and size), wired into fe, be and net. The skills approve only `low`; a clean `medium` or `high` review is a comment ending `Ready for human approval`. Bot PRs are no longer skipped by author, only by `RISK low`. BE triage no longer lowers the tier for `.github/`, `devops/` and Dockerfiles. Evals: `common/evals/run-risk-evals.sh` (25), and 6 new lint cases (R14). On today's 13 real PRs: 3 high, 8 medium, 2 low.

### Original note

Classify every PR as high, medium or low risk, and use the tier to set how far automation may go. High risk always needs a human approval; the skill never approves it. The goal is to stop people from merging on the bot's approval alone.

What exists today, for reference:
- be: `triage.sh` prints `TIER` from size plus hints (security, contract, state, llm-behavior, library).
- net: `triage.sh` only routes (maestro or general). Approval is decided only from Critical or High findings.
- fe: `triage.sh` fails open on every PR. Approval means "no failed category".
- None of the three ties the approval to the risk of the change.

### Part 2 example: dependency bumps (Slack thread in #C0CHPHCPPHB, 2026-12)

Four dependabot PRs on degreed-coach-builder: #1985 (aiohttp 3.14.4), #1981 (pypdf 6.0.0 → 6.21.4), #2004 (urllib3 2.8.0 in a test env) and #2001 (PyJWT 2.15.0, plus a commit bumping redis-entraid). The BE skill skipped all four in about 15 s each, because its pre-flight stops on bot authors. Two of them already had a human approval.

Each skip still cost about 97K tokens. The skill reads all of itself before the author check runs.

The risk is not the same across the four:
- #2001 changes the JWT library that `middleware` uses for auth, and its head commit is a person's follow-up, not the bot's. That is high risk.
- #1981 jumps 21 minor versions of the PDF parser behind attachments. That is medium risk.
- #2004 touches only a test env. That is low risk.

"Bot author → skip" treats all of them as no risk. The risk tier must come from what changed (an auth or crypto library, a parser of user files, a major or large version jump), not from who opened the PR. A high-risk dependency bump needs a human approval and a short review (changelog breaking changes, and the call sites of that library). Run the author check before the skill loads everything, so a real skip costs little.

## Test run of v2.12 + risk tiers (2026-12-10, local mode, nothing posted)

| PR | Old skill | New skill | Fresh review (2026-12-09) |
|---|---|---|---|
| 4972 | Approved (earlier rounds) | Changes requested. High: a Deny declines every proposal, and any new card clears every decline. Medium: an earlier decline blocks a later approval. High contract: `DENIAL_REASON` change needs degreed-assistant#505 and Degreed#59145 first. Risk medium. | High: one card's answer applied to every proposal. Found again. |
| 4949 | Approved | Questions open: the server reads 3 files and 5 MB each, the composer allows 10 MB and any number of files (degreed-assistant `attachments.py:52-53`). Risk raised low -> medium because the PR crosses a repo. | The same limits gap. Found again. |

Gaps the run showed:
- Triage did not route fe-impact-analyzer on 4949 (attachment types), so the orchestrator did the cross-repo check itself. Route attachment and protocol-constant changes to impact.
- On 4949, two agents failed check-report the first time because they had not read the standards. One follow-up each fixed it.
- The orchestrator wrote risk.txt with a heredoc, not the Write tool. The content was the same, so this is harmless.
