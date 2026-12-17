# Repo patterns (read by py-design-advisor)

How we solve recurring design problems in the Python services. The advisor names a pattern from here when one applies, and judges a PR against it.

**Status:** `agreed` (the team decided; review against it) | `proposed` (a candidate from research; offer as an option only).
**Adding an entry:** only after a decision, with a primary-source reference and the repo file that implements it. Link the research note in `research/<topic>/README.md`. No entry without a source.

## Entry format

```
### <Pattern name>  — status: agreed | proposed
Problem:   <the recurring situation>
Pattern:   <what to do, in 3-6 lines>
Avoid:     <the workaround it replaces>
Source:    <URL: the fact it supports> | repo code: <file:line>
Used in:   <file:line | none yet>
Research:  <research/<topic>/README.md | none>
```

## Entries

### Keep finished work when a time budget runs out — status: proposed
Problem:   A per-unit `asyncio.wait_for(N s)` cancels the whole unit when it fires, so work already finished is discarded (translation: a finished language marked Failed, PD-140253).
Pattern:   Write each finished sub-result into a shared structure as it completes. Bound the unit with one budget (an absolute deadline, `asyncio.timeout_at`, on the monotonic clock) and, when it fires, return what finished and mark only the rest failed with an explicit partial status. Check the deadline before starting each new sub-step (chunk, retry round), not only inside one.
Avoid:     A second timer or fixed reserve racing the outer timeout, covering only one inner loop.
Source:    https://docs.python.org/3.12/library/asyncio-task.html: `wait_for` cancels the task on timeout and raises `TimeoutError`; cancelling `gather()` cancels its unfinished children; `timeout_at` takes an absolute time.
Used in:   none yet (PR #2120 is a stopgap that does not follow it)
Research:  research/translation_retry_timeout/README.md (in degreed-coach-builder). Not yet decided by the team; whether the .NET callback accepts a partial status is unverified.

### Rank retry attempts by the whole gate, not one score — status: proposed
Problem:   "Keep the best attempt" ranks by `overall_score` only, so an attempt that fails a deterministic heuristic (a missing `{placeholder}`) with a high LLM score beats a heuristic-clean attempt (`llm_provider.py` ~1422, `quality_validator.py` ~470-505).
Pattern:   Rank by `(heuristic_passed, overall_score)`, so a template-breaking attempt never wins on score alone.
Avoid:     Comparing a single number that one layer of the gate does not feed.
Source:    repo code: backend/app/services/translation/llm_provider.py, quality_validator.py (read on main, not run)
Used in:   none yet
Research:  research/translation_retry_timeout/README.md
