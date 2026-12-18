## Review Summary

**Triage plan:** Size tiny | Agents run: fe-combined-reviewer, fe-logic-reviewer
**CI:** red: `app-lxp:test:ci` fails in `apps/lxp/src/app/maestro-studio/components/coach-builder-share/coach-builder-share.component.spec.ts`

### Scoreboard
| Category | Status | To address |
|---|---|---|
| Tests | 🔴 Fail | 1 High |

### Things to address

#### Tests
- `apps/lxp/src/app/maestro-studio/components/coach-builder-share/coach-builder-share.component.spec.ts` - **High** - Rule - the ReBAC audience test fails in CI.
  Fix: fix the assertion.

Coverage: all 2 selected reviewers ran

**Not verified:** none

**Review result:** Changes requested

---
🤖 AI-assisted review (review-prs skill). Findings were checked against the PR head.
