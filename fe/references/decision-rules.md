# Decision Rules

## Practical Validation Filter

Filter theoretical/hyperbolic findings before making a decision.

### Step 1: Evaluate Probability

Infer from actual code, not theory:

| Level | Description |
|-------|-------------|
| **High** | Reachable in common user flows |
| **Medium** | Reachable via uncommon but realistic actions |
| **Low** | Requires unusual state combination |
| **Extremely Rare** | Requires contrived/artificial conditions |

### Step 2: Evaluate Impact

| Level | Description |
|-------|-------------|
| **Critical** | Security breach, data loss, app crash, accessibility barrier |
| **Moderate** | Incorrect UI, degraded UX, partial failure |
| **Minor** | Cosmetic issue, localized bug |
| **Cosmetic** | Style preference, no functional impact |

### Step 3: Decision Matrix

| Probability | Critical | Moderate | Minor | Cosmetic |
|-------------|----------|----------|-------|----------|
| **High** | Keep | Keep | Keep | Drop |
| **Medium** | Keep | Keep | Downgrade | Drop |
| **Low** | Keep | Downgrade | Drop | Drop |
| **Extremely Rare** | Downgrade | Drop | Drop | Drop |

**Rules:**
- **Keep** if: Probability >= Medium AND Impact >= Moderate, OR Impact = Critical AND Probability >= Low
- **Downgrade** if: flagged Critical/High but probability is Low
- **Drop** if: Probability = Extremely Rare, OR Impact = Cosmetic

---

## Decision

Applied after the filter, per included category (categories: Architecture & Quality, Logic, Angular, Tests, Accessibility, Apollo & Styling, Security & Performance, Contract).

- Category is `🔴 Fail` only if it has at least one Critical or High finding. Otherwise `🟢 Pass` (including no findings).
- Medium and Low never fail a category; they go in "Things to address". Suggestions never affect the result. **Readability rules never block on their own:** a verified stacked-class-binding (`CLASSBIND?`), restating or narrating comments (`COMMENT?`), naming (`NAME?`) or One entry point (`PARALLEL?`, `FLAGARG?`) finding is still a Medium Rule under Things to address, listed first in its category with the label `fix before merge`, but the category stays `🟢 Pass` because of it. A review whose only Medium items are these is `Approved`. Why: on 2026-12-09 about 70% of the blocking items in 23 rounds on five PRs were these rules. Each round raised new ones, the PRs stayed blocked for a day, and a High logic bug on one of them was missed while the rounds went to names and comments. A behaviour finding blocks; a style finding is asked for, not enforced. **Exception, the One entry point rule fails Architecture & Quality** when the left-behind copy still decides behaviour differently from the fixed one (two paths, two answers): that is a logic risk, not style.
- **Exception, unmet PR promise:** a verified finding that behaviour the PR body or ticket says it delivers is not delivered (for example "restores thumbs-down" and the button never renders), or that the spec added for it passes without the behaviour, fails the category it belongs to (Logic, and Tests for the spec) even at Medium. Quote the PR sentence and the line that contradicts it. A reviewer re-reviewing a PR it already approved applies the same rule to what is still open.
- **Naming:** a verified naming finding (passes.md Code Quality, Naming: a declared name that breaks rules 1-7, or an existing name that hides conditions the changed lines depend on) is posted as Medium, `fix before merge`: one finding per file listing each `old` → `new`, plus one finding per misleading gate name; counted in "To address". It does not fail the category (see above). A gate name that makes the code read as doing something it does not (a reader would change it wrongly) is a Logic finding instead, rated by the filter.
- **Design and intent** (Step 1b of SKILL.md): a verified design finding fails Logic or Architecture & Quality like any other finding, by its own severity. A state bug found by the trace (two features meeting on shared state) is High when the ticket's own bug comes back through it.
- **Open questions for the author:** a question only the author, product or the backend owner can answer, whose answer decides whether the change is correct (a limit the UI shows but does not enforce, a removed path with no replacement, a payload the backend has not agreed), goes under `### Questions before merge`. Such a review cannot be `Approved`: post it as `--comment` with the result line `**Review result:** Questions open`. A question that does not decide correctness is a Suggestion.
- Result, first match wins: at least one category failed -> `**Review result:** Changes requested` (`--request-changes`; open questions are still listed). Else an open question -> `**Review result:** Questions open` (`--comment`). Else risk is high (`risk.txt`, SKILL.md Step 0.2d) -> `**Review result:** Ready for human approval` (`--comment`). Else `**Review result:** Approved` (`--approve`).
- **Why high risk is not approved:** this skill posts from a person's login, so GitHub, CODEOWNERS and `bot-approval-guard` count its approval as a human one. For high risk, `Ready for human approval` says the review is done and clean, and the code owner of the risky path (`WHY` names it) approves. Medium risk is approved since 2026-12-14, by the owner's decision, knowing that such a PR can then merge with no person reading it and that on 2026-12-09 the skill approved earlier rounds of a medium-risk PR (#4972) with a High logic bug. Research: `research/risk-tagging-prs.md` (Kamei et al. 2013, McIntosh et al. 2014, NIST AI 600-1 on over-reliance). **No disclaimer:** the review is posted under a person's login but is automated, so do not write about approving in the first person (no `I am not approving`, `I approve`, `my review`) and do not add a sentence asking for an approver. Leave it unapproved and let the `**Risk:**` line (tier and the paths in `WHY`) say it.
- **Earlier reviews by this skill stay in force on GitHub until replaced.** A `--comment` review does not clear an earlier `--request-changes`, so on 2026-12-09 two PRs stayed blocked after every item was fixed. Before posting, read this skill's latest earlier review state (Step 1.2 says how to tell the skill's reviews from a person's). If it is `CHANGES_REQUESTED`: post `--approve` or `--request-changes` when the result allows it (either replaces it). When this review is `--comment` (incomplete, or questions open) and every item of that earlier review is FIXED, dismiss it after posting (only this skill's own review, never a person's): `gh api -X PUT repos/<OWNER>/<REPO>/pulls/<PR_NUMBER>/reviews/<REVIEW_ID>/dismissals -f message="Superseded by the review at <head sha>: the requested changes are fixed." -f event=DISMISS`. When an item is still open, say in the Summary that the earlier request for changes still stands and which item keeps it.
- Incomplete review (gh failure, a review unit or the cross-unit pass not completed, a planned agent not run for any reason including cost, incomplete diff, agent error/timeout, area "not completed"): `--comment` only, no result line, add `Not verified` using the words `not completed` (`scripts/lint-review.sh` keys on them). **An agent that ran but whose report fails `check-report.sh` after its one follow-up is not an incomplete review** when the orchestrator opened the files it lists and re-checked each of its findings: write `Not verified: <agent> report check (<what was missing>); its findings were re-checked by the orchestrator` and decide normally. Only an agent that did not run, errored, timed out, or whose findings were not re-checked makes the area `not completed`.
- PR body says it must be held/paired with another change: add a short "Before merge" note under Things to address; the rule above is unchanged.

## Severity triggers

These classify findings (labels: Critical|High|Medium|Low). Every surviving finding is posted with its label.

### Critical
- Security vulnerabilities (XSS, exposed secrets)
- Data loss or broken core flow

### High
- A test in a spec this PR changes fails in CI (`ci-failures.txt` marks it `IN-PR`; run is for the PR head): cite the spec and line from the CI excerpt, say whether the assertion or the code is wrong or that you could not tell, and fail the Tests category. If the run is `STALE`, say so and do not rate it
- Actionable bugs or logic errors (post-filter)
- Accessibility violations (WCAG 2.2 AA)
- Missing or meaningless tests for new logic (N/A for config/docs)
- Memory leaks, RxJS misuse (below)

### Medium / Low
- Medium: deviations from Angular 22 patterns with real impact
- Low: nits, e.g. redundant `OnPush` or `standalone: true` (defaults in Angular 22)

### Bugs & Logic (High)
- Actionable bugs or logic errors (post-filter)
- Missing error handling for likely failure modes

### Memory Leaks
- Unhandled subscriptions (missing takeUntilDestroyed/unsubscribe)
- takeUntilDestroyed() called outside injection context without DestroyRef
- FormGroup valueChanges/statusChanges without cleanup
- Event listeners without cleanup
- Timers without cleanup
- DOM references held in closures

### RxJS Operator Misuse
- switchMap on form submit (loses requests) → use exhaustMap
- mergeMap on search typeahead (race conditions) → use switchMap
- concatMap on typeahead (queues all, slow) → use switchMap
- Nested subscribes (callback hell) → use higher-order operators
- Missing debounceTime on search input
- Missing distinctUntilChanged on form valueChanges
- catchError outside switchMap (kills stream) → move inside
- subscribe() just to set property or signal → use async pipe or toSignal()
- BehaviorSubject for simple local state → use signal() (signals first)
- effect() that writes to a signal → use computed()/linkedSignal()
- toPromise()/firstValueFrom() when observable works

### Forms (Signal Forms are the standard)
- New reactive or template-driven forms (use Signal Forms, @angular/forms/signals); existing reactive forms are not a violation unless newly written
- Apollo controls not bound with [formField]
- ControlValueAccessor or ngDefaultControl added to an Apollo control (silently disables form binding)
- required() on an array-valued field without minLength(path, 1)
- Missing error display for invalid fields
- Existing reactive form: valueChanges subscription without takeUntilDestroyed

### SOLID Violations
- Components/services >300 lines with multiple responsibilities
- Methods >50 lines that should be broken down
- God services mixing HTTP + state + UI

### Tests
- Missing tests for non-trivial changes
- Low-value tests (just "should create")

### Security
- XSS vulnerabilities
- Exposed tokens/PII

### Angular Anti-Patterns
- @Input/@Output instead of input()/output()
- Explicit changeDetection: OnPush (Low nit; default in v22, only Eager to opt out, with a reason)
- Constructor injection instead of inject()
- @HostBinding/@HostListener instead of host object
- standalone: true (Low nit; the default, never set it)
- @ViewChild/@ViewChildren/@ContentChild(ren) instead of signal queries
- New singleton using @Injectable({ providedIn: 'root' }) instead of @Service
- HttpClient instead of NgxHttpClient in LXP code
- mutate() on signals instead of update()/set()
- ngOnInit() {} or other empty lifecycle hooks
- ngStyle instead of style bindings; `ngClass` maps and stacked `[class.x]` bindings that repeat one condition (Medium, mandatory: collapse into one computed class string bound with `[class]`)
- Comments that restate the code, narrate, run multi-line or sit on obvious members (Medium, mandatory when a file adds 3 or more: keep only a one-line non-obvious why)
- *ngIf/*ngFor instead of @if/@for
- Globals/arrow functions/regex in templates

### Architecture
- Service layer boundary violations
- DRY violations
- Circular dependencies

### Accessibility (WCAG 2.2 AA)
- eslint-disable comments silencing a11y rules
- div/span with (click) instead of button/a
- Skipped heading levels within routed content (the LXP shell renders the page h1, so routed content starting at h2, including da-page-header, is correct)
- Missing focus trap/restoration
- Interactive elements not keyboard accessible
- Missing da-icon ariaLabel
- aria-live inside @if
- Placeholder-as-label
- Using native disabled instead of aria-disabled
- Hardcoded colors (may fail contrast)

### Learning Platform A11y (LXP-specific)
- Video without captions or transcript
- Auto-playing media without pause/stop
- Missing skip-to-content link
- Quiz/assessment timeout not adjustable
- Progress indicators not announced to screen readers
- Form errors without correction suggestions
- Drag-and-drop without keyboard alternative
- Touch targets smaller than 24x24px

### Nx Monorepo
- Relative imports across library boundaries
- Missing @degreed/* prefix
- Missing barrel exports

### Code Reuse & Duplication
- Creating component when similar exists
- Duplicate methods across services
- Not using Apollo/shared components
- Copy-pasted code blocks (DRY violation)
- Reinventing existing utilities (stopEvent, isNullOrEmpty, formatDate, etc.)
- Custom debounce/throttle instead of rxjs operators
- Custom deep clone instead of structuredClone/getDeepCopy

### Dead Code & Unused Variables
- Unused variables in computed()/functions
- Unreachable code after return/throw
- Empty catch/if/else blocks
- Commented-out code blocks (should be removed)
- TODO/FIXME without ticket reference
- Unused imports

### Common Developer Mistakes
- Custom stopEvent() instead of e.preventDefault()
- filter()[0] instead of find()
- filter().length instead of some()/every()
- indexOf() !== -1 instead of includes()
- || for defaults instead of ?? (nullish coalescing)
- && chains instead of optional chaining ?.
- document.querySelector instead of viewChild()
- innerHTML instead of Angular binding
- Observable<any> or Promise<any> return types

### Regression / Impact
- Breaking changes to shared components without migration
- Changed Input/Output signatures that break consumers
- Removed exports still imported elsewhere
- Shared library changes that affect multiple apps
- Library/component API used incorrectly (missing subscriptions, wrong types)

### Apollo/Design System
- Hardcoded colors instead of tokens
- Custom button styles instead of tw-btn-*
- Custom CSS instead of Tailwind

### i18n
- Hardcoded user-facing strings without translation
- Not using DgxTranslatePipe

---

## Special Cases

### Styling-only PRs
- Focus: Tailwind, design tokens, responsive
- Tests: Usually N/A

### Config-only PRs
- Focus: Correctness
- Tests: Usually N/A

### Documentation PRs
- Focus: Accuracy
- Tests: N/A

### Test-only PRs
- Apply stricter test quality standards
