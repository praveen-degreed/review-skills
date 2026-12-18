## Review Summary

**Risk:** medium - shared state: service, store or facade (x.service.ts) | Approve: a person

**Triage plan:** Size typical | Agents run: fe-logic-reviewer, fe-combined-reviewer | Passes: Angular, Quality
**CI:** green

### Scoreboard
| Category | Status | To address |
|---|---|---|
| Logic | 🟢 Pass | 1 Medium |
| Architecture & Quality | 🟢 Pass | 0 |

### Things to address

#### Logic
- `apps/lxp/src/app/access/audience.service.ts:20-22` - **Medium** - Rule - `forkJoin` sends every DELETE at once.
  Fix: cap concurrency.

### Suggestions (max 3)
- `apps/lxp/src/app/access/audience.component.ts:3` - consider a `switchMap` for `onSearch`.

Coverage: all 2 selected reviewers ran

**Not verified:** Jest, lint and tsc were not run.

**Review result:** Ready for human approval

---
🤖 AI-assisted review (review-prs skill). Findings were checked against the PR head.
