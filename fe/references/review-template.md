# Review Comment Template

Write the body to a temp file and post ONE review, by result (rules in `decision-rules.md` Decision):

```bash
gh pr review <PR_NUMBER> --repo <OWNER/REPO> --approve --body-file <file>
gh pr review <PR_NUMBER> --repo <OWNER/REPO> --request-changes --body-file <file>
gh pr review <PR_NUMBER> --repo <OWNER/REPO> --comment --body-file <file>
```

`--comment` for `Questions open` and `Ready for human approval`, and for an incomplete review (no result line).

## Finding format

Each finding:

```markdown
- `file:line` - **Critical|High|Medium|Low** - Rule|Suggestion - one-sentence issue.
  Fix: <one line>
  ```ts
  <sample code, no comments>
  ```
  Source: `in-repo/file.ts:line` (preferred), else official link ONLY if given in references. No source: omit the line. Never invent URLs.
```

A finding that repeats across files is ONE bullet with up to 5 backticked cites and "N more" (`` `a.ts:10`, `b.ts:42` (+3 more) - **Medium** - Rule - ... ``). Use the full repo path from `files.txt`. Every cite is checked with `scripts/verify-citations.sh` (Step 3) and the whole file with `scripts/lint-review.sh` (Step 4) before posting.

## Template

```markdown
## Review Summary

**Risk:** <high|medium|low> - <the WHY lines from risk.txt, joined with "; "> | Approve: <skill (low, medium) | the code owner of <path> (high)>
**Triage plan:** Size <class> | Agents run: <list> | Not run: <list> | Passes: <list>
**Review units:** [chunked PRs only: N units - `unit-01` files/+adds, ...; cross-unit pass run / skipped]
**CI:** green / red - [failing checks and the cause from ci-failures.txt: the failing spec and assertion, or "cause not readable here"]
**Summary:** [optional, one line]

### Scoreboard
| Category | Status | To address |
|---|---|---|
| Architecture & Quality | 🟢 Pass | 2 |
| Logic | 🔴 Fail | 1 Critical/High, 1 Medium/Low |
| Accessibility | 🟢 Pass | 0 |

Coverage: all <n> selected reviewers ran    <!-- or: Missing coverage: <agent list> (skipped or failed); then the result is never Approved or Ready for human approval -->

### Things to address
Critical/High first, then Medium/Low, grouped by category. Architecture & Quality keeps layer sub-groups (File/Module, Class/Component, Function, Naming, Statements). Omit empty groups.

#### Logic
*(Findings in the format above.)*

**Before merge:** [only if the PR body says it must be held/paired with another change]

### Questions before merge
[Only when an answer decides whether the change is correct. Numbered, one line each, naming who can answer (author, product, backend owner). Omit the section when there are none.]
1. ...

### Suggestions (max 3)
- `file:line` - [suggestion]

### Follow-up, not for this PR (optional, max 1)
[The design-smell note from the Simplifier pass. Omit when there is none. Never affects the result.]

<details>
<summary>Dropped/Downgraded Findings (N filtered)</summary>

| # | Finding | Severity | Outcome | Reasoning |
|---|---------|----------|---------|-----------|

</details>

**Not verified:** [unavailable checks, areas not completed, or "none"]

**Review result:** Approved | Changes requested | Questions open | Ready for human approval

---
🤖 AI-assisted review (review-prs skill). Findings were checked against the PR head.
```
