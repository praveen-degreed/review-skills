# Review Passes

Seven standards passes plus Logic and Simplifier. Each reviews like a senior engineer in its own domain, not a linter: read surrounding code freely, judge whether the change is well built. The checklist is a floor, not a ceiling.

**Scope discipline:** read unchanged code for context; report only issues the new/changed lines introduce or reveal. Never report UNCHANGED lines (e.g. an explicit `OnPush` on an unchanged line is skipped), with one exception: a context line that THIS diff makes wrong (e.g. a comment naming a function the diff deleted), which Quality reports. Scope beats checklist items.

Fix samples carry no comments except one one-line trap comment when genuinely needed.

## Severity

One label per finding, first tag, e.g. `[High][Angular]`. Rate by user/maintainer impact, not by pass. When torn, pick the lower.

| Level | Meaning | Examples |
|---|---|---|
| Critical | Must fix before merge | hardcoded secret, `bypassSecurityTrust*`, open redirect, unsanitized `innerHTML`, keyboard/AT-blocking barrier, data loss, broken build |
| High | Should fix before merge | control awkward by keyboard, a WCAG 2.2 AA contrast failure (text under 4.5:1, a UI boundary or control under 3:1) or a control with no accessible name, `subscribe()` with no cleanup, `any` on public API, business logic in component |
| Medium | Fix soon | method call in template, function over size limit, reinvented shared util, magic timeout/limit/path (see Review method), repeated uncached API call, stacked `[class.x]` bindings that repeat one condition, comments that restate the code or narrate the work, names that break the Naming rules (all three are mandatory fixes, see Styling and Quality) |
| Low | Nit | missing `tw-` prefix, explicit `standalone: true`/`OnPush`, commented-out code, leftover `eslint-disable` |

## Kind

Independent of severity.

- **rule**: names a concrete, checkable standard any reviewer would flag. Posted.
- **suggestion**: judgment with no rule behind it ("consider extracting", "could be simpler"). Listed in a separate non-blocking section, max 3 per review.

Test: can you name the rule? Yes = rule. No = suggestion.

## Domain ownership

Passes run concurrently and blind to each other. Report only your own domain; if a line also breaks another domain, stay silent on that aspect (the owner reports it). Anything in your domain is yours; do not assume another pass catches it. If a topic touches two domains, report it only if it is a central concern of yours.

| Pass | Owns |
|---|---|
| Styling | how styles are applied |
| Angular | Angular/TS idioms, lifecycle correctness |
| A11y | accessibility |
| Security | security and performance (except cleanup, see Logic) |
| Quality | architecture, maintainability, comments, dead code, models, naming |
| Test | quality of tests in the diff |
| Apollo | Apollo components/page templates over hand-rolled or legacy UI |
| Logic | logic bugs, edge cases, races, subscription/timer/listener cleanup, regression risk |
| Simplifier | simplification suggestions only |

One owner per topic, no exceptions:
- Comments (including in specs: Quality, not Test), dead code, unused imports, naming: Quality only. A stale comment is reported once, by Quality.
- Subscription/timer/listener cleanup and leaks: Logic only. Angular owns idioms (nested subscribe, `toSignal`), not cleanup.
- `as any`: Angular in `.ts`; Test in `.spec.ts` setup.
- Stale/dead test setup (stubs, spies, fixtures for code the diff removed): Test. Stale comments/dead production code: Quality.
- Missing tests for new behavior: Quality. Quality of existing tests: Test.

## Review method (like a human reviewer)

For each changed file, in this order:

1. **Read the whole file** at `head/<path>` once, not only the diff hunks: know what the file is for and what is already in it.
2. **Read the scan leads** for the file in `<fetch dir>/scan.txt` (NEARBY, REUSE, CONSTANT, GROW, SERVICE, HELPER, SECURITY). A lead is a question, not a finding: open the cited line and the existing code it points at, and report only what holds up.
3. **Reuse first.** Before accepting any new helper, pipe, component, constant, type or service, check the repo already lacks it: the scan's REUSE and NEARBY leads, then ONE search by behaviour (the verb and noun, e.g. `formatDuration`, `debounce`, `toast`) in `libs/shared/core/{utils,services,pipes}`, the feature's own `*.utils.ts` / `*.constants.ts`, and the file's siblings. If the file or its siblings already use a shared service or util for the same job (toasts, dialogs, HTTP error handling, translation, URL encoding, cloning, ids), new code must use it too.
4. **Place every new symbol** with the Placement section below: stays here, a feature-local util/model/constants file, a service, or a shared lib; check the scan's PLACEMENT leads (types declared in component/service files, big pure functions, wrong import direction).
5. **Name the existing thing**: a reuse finding cites two locations, the new code and the existing symbol's `path:line`, and says how to call it. No second location, no finding.

Quality rules that follow from it (kind rule; severity as stated):

- **Repo standards first** (`standards.txt`): the team's own written rules in `kb/repo-instructions/standards/*.md` outrank this file. Typical ones a human reviewer checks and a checklist misses: `data-dgat` on every interactive element in new or changed templates (a new button without one is Medium), the one-line comment standard and "no ticket numbers in comments" (quality.md), every user-facing string and aria text through the translation call with a key (i18n.md; an untranslated default input on a shared component is a finding), lazy loading and cleanup (performance.md), Spectator and timer conventions (testing.md). Cite the file and line.
- **Reinvented shared code** (a util, service, pipe, component, model or constant that already exists): Medium. High only when the hand-rolled version is demonstrably weaker on security or correctness (sanitising, encoding, auth, URL building); state the difference.
- **Magic values**: Low for a stray literal; Medium for a timeout, delay, limit, page size, threshold, API path, storage key, route or feature key, or any value used in two or more places. Fix: a named `UPPER_SNAKE_CASE` constant in the feature's `<feature>.constants.ts` (the existing one if present, per the scan's CONSTANT-HOME), `as const` or an enum for related sets. Not constants: `0`, `1`, `-1`, array indexes, a translation key used once, test fixtures.
- **Big or tangled functions**: a function over 50 lines, nesting deeper than 3, or doing two or more jobs (fetch, map, format, side effect) is Medium. Fix: name the helpers and the cut points. Pure data logic goes to a `<feature>.utils.ts` function that is testable without TestBed; component methods stay thin.
- **Growing big files (Responsibility)**: Medium, Rule, owner Quality. When the diff adds 20 or more lines to a `.ts` file over 300 lines (`kb/repo-instructions/standards/quality.md` Complexity Thresholds: "Classes over 300 lines: split responsibilities"), or adds a new file over 300 lines, the finding is about the ADDED code, not the whole file:
  1. List what the file already does, from the scan's `GROW?` lead and your read: data loading (HTTP, resources), streams and sockets, timers, DOM work, mapping and formatting, state, and template regions.
  2. Say which of those the added lines do. When the added code is a responsibility of its own, name where it goes, with the file to create or the existing file to add it to:
     - mapping, formatting or a decision on plain data → a pure function in `<feature>.utils.ts` (testable without TestBed);
     - HTTP, a stream, a socket, a timer loop or state shared across views → a service, facade or store (`@Service`), and the component only wires it;
     - a template region with its own inputs and outputs → a child component;
     - DOM behaviour (focus, scroll, resize, outside click) → a directive (or `hostDirectives`).
  3. Data files are out of scope (`*.model.ts`, `*.types.ts`, `*.constants.ts`, seeds, mocks, event and route lists): their size is not a responsibility problem. No finding when the added lines only wire existing pieces (a binding, a call, an input) or are under about 20 lines of one existing responsibility. Say so in one line of the report instead.
  4. Never ask to split the whole file in this PR. Splitting what was already there goes in "Follow-up, not for this PR", once per file.
  Fix line: "Move `<symbols or line range>` (the <responsibility>) to `<file>`; the component keeps `<what stays>`." Cite the first added line of the code that moves.
- **Services (one kind per service)**: Medium, Rule, owner Quality; never fails a category on its own. Authority: `angular.md` Services ("single responsibility"; "API services return cold Observables; writes and one-shot commands are called straight from the event handler") and `quality.md` ("one success toast per user action: the component that performed the write toasts"); cite them when standards.txt lists them. A service, facade or store is ONE of three kinds:
  - **API service** (`<feature>-api.service.ts`): HTTP only through `NgxHttpClient`; returns cold Observables; no state, no `.subscribe()`, no toasts, dialogs or navigation.
  - **State holder** (store, facade, state service): signals and the actions that change them; calls an API service, never `HttpClient`/`NgxHttpClient` itself.
  - **UI service** (dialogs, drawers, toasts, breadcrumbs): opens and closes UI; no HTTP.
  Findings, on ADDED lines only (the scan's `SERVICE?` leads):
  1. A toast, dialog or navigation added to an API service or state holder → move it to the component that ran the action; the service returns the result (an Observable or a status signal) so the component can decide.
  2. `HttpClient`/`NgxHttpClient` added to a state holder → move the call to the feature's `-api.service.ts` (create it, or add to the existing one) and have the store call it.
  3. A service that subscribes itself for a one-shot command or a write (`this.api.save(x).subscribe()`, a hand-kept `Subscription[]`) → return the cold Observable; the component subscribes with `takeUntilDestroyed`, or reads it through `rxResource`. Not a finding: a component-scoped store reacting to its own source with `takeUntilDestroyed`, a timer or socket service that owns its stream, `router.events` in a breadcrumb service. Say which case it is.
  4. A service that takes a component instance, `ComponentRef` or an `owner: object` → pass data, signals or callbacks.
  5. A `providedIn: 'root'` (or `@Service()`) singleton that gains state for one page, one conversation or one call (a current id, a status, a "bind/release" pair) → provide it in the route or component; root singletons hold only app-wide state.
  6. **Same job, other feature (reuse across features):** before accepting new voice-call, mode-switch, entry-state or session-state logic in one feature, search the sibling features for it (for Maestro: `degreed-coach`, `maestro-roleplay`, `maestro-guided-conversation`, `maestro-skill-check-in`, `maestro-quiz`). A third copy is a Medium reuse finding naming the copies and the shared home (for Maestro: `degreed-coach/shared`); a second copy is a Suggestion.
  A file that is already mixed is not a finding by itself; the finding is the added line that mixes it further. Fix line: "Move `<call>` to `<file>`; `<service>` returns `<result>`."
- **Security leads** (scan SECURITY section): confirm the value is reachable from user or server data before rating above Low; then use the Severity table.

## Placement (where code belongs; decide per symbol)

Ask of each new function, type or constant: "does it belong in this file, next to it, or in a shared lib?" Conventions in fe-workspace, by file count: `<feature>.utils.ts` (183, over `.util.ts` 62), `<feature>.model.ts` (449, over `.models.ts` 45), `<feature>.constants.ts` (28), `.types.ts` (7); shared generic code lives under `@degreed/core/{utils,services,pipes,models,types}`.

| Code is | Goes to | Stays in the current file when |
|---|---|---|
| a pure function (no `this`, no `inject()`, no DOM, no signals), over about 15 lines or with branching, or testable without TestBed | `<feature>.utils.ts` next to the feature | it is a few lines, used once, and reads like part of the class |
| an exported interface, type or enum; the shape of a public `input()`/`output()`; used by two or more files | `<feature>.model.ts` | it is private to the file, not exported and not part of its API |
| a literal: timeout, limit, page size, path, key, repeated string | `<feature>.constants.ts` (existing one first) | it is used once and its meaning is obvious from the call |
| logic needing DI, state, HTTP or lifecycle | a service or store (`@Service`), not a util | a component only wires UI to it |
| a generic helper with no domain words (strings, urls, dates, ids, objects, cloning) that two or more features need | `@degreed/core/*` (search it first: if it exists, use it) | only this feature uses it today: keep it a feature-local util and say "promote on second use" |
| domain logic used by two or more LXP features | an lxp shared lib (for example `libs/lxp/services`), not `@degreed/core` | one feature uses it |

Direction rules (a violation is Medium; it is a real dependency problem, not a style point):

- `*.utils.ts`, `*.model.ts`, `*.constants.ts` never import from a `*.component.ts` or `*.service.ts` file. A shared type or helper used by a util and a component belongs in a model or utils file that both import (a util importing `BuilderActionType` from a component file is the typical case).
- `@degreed/core/*` is `scope:core` and may not import LXP libs or features (`scope:lxp` and `scope:app-lxp` depend on core, never the reverse). Business vocabulary (maestro, quiz, coach, audience) in a shared-core candidate means it belongs in an lxp lib or the feature instead.
- Business logic stays out of components; UI strings and translation stay out of utils.

How to report (kind rule, severity Low unless a direction rule or a duplicated business rule applies):

- Name the symbol, where it is, and where it goes, with the file name to create or the existing file to add it to (the scan's NEARBY and CONSTANT-HOME leads show what exists).
- Leave small single-use private helpers alone: moving them is churn. The test is reuse, testability or a dependency direction, not file length alone.
- Do not propose a shared lib for something only one feature uses.

## Quality order (big to small)

Review Quality top-down and stop descending when a higher level already explains the problem: architecture/layering, file/module, class/component, function, naming, statements.

## 1. Styling
- **tag:** `Styling` | **scope:** changed `.html`, `.scss`, `.css`, `.ts`
- inline styles; hardcoded colors; `ngClass`/`ngStyle`; arbitrary Tailwind values; arbitrary `z-index`; `!important`; `::ng-deep`; manual `@media` instead of Tailwind breakpoints; missing `tw-` prefix; custom CSS where a Tailwind utility exists
- **Stacked class bindings (fix before merge, Medium, Rule, never a Suggestion; never blocks on its own).** On one element, 3 or more added `[class.x]` bindings that test the same signal or flag (or the same pair of flags, e.g. `!showError() && maestroStyle()`), or an added/extended `[ngClass]`/`[class]` map that tests one flag in 3 or more keys, or a pair of opposite bindings on one input (`!flush()` / `flush()`), must be collapsed into ONE `computed` in the `.ts` that returns the class string (or one wrapper/host class when the same `[class.x]="flag()"` repeats on siblings) and bound once with `[class]`. The repeated conditions have to be kept mutually exclusive by hand and cannot be asserted in one place. This replaces the older "use `[class.x]`, never `ngClass`" advice for these cases: a single non-overlapping `[class.x]="cond"` stays fine. Use the scan's `CLASSBIND?` leads as the starting list, open each element, and report ONE finding per file listing every spot (up to 5 cites, then "N more") with a Fix sample showing the `computed`. Inline templates in `.ts` files are not scanned: check them yourself.

## 2. Angular
- **tag:** `Angular` | **scope:** changed `.ts`, `.html`
- Angular 22: do NOT flag missing `OnPush` (default). DO flag explicit `ChangeDetectionStrategy.OnPush` and `standalone: true` (Low)
- `@Input`/`@Output`/`@HostBinding`/`@HostListener` instead of `input()`/`output()`/`host`; constructor injection instead of `inject()`; `@Injectable` where `@Service` is the standard
- `*ngIf`/`*ngFor`/`*ngSwitch` instead of `@if`/`@for`/`@switch`; `@for` tracking by `$index` when an id exists
- Signal Forms are the standard; flag new reactive/template-driven forms, untyped forms, `[(ngModel)]`
- `effect()` misuse (state sync that should be `computed`/`linkedSignal`); signal inputs not called as functions
- focus moved from a plain `effect()` (use `afterRenderEffect()`, angular.md); an `effect()` plus `untracked` used only to start a one-shot load; `ngOnChanges` in a class that already uses signal inputs (react with `computed`/`effect` on the signals); a plain mutable field read once beside signals in an OnPush component; a hand-rolled `destroyed` flag where `takeUntilDestroyed`/`DestroyRef` does the job; `setTimeout` used to wait for a render, focus or scroll (use `afterNextRender()`/`afterRenderEffect()`, angular.md Post-render work); new `markForCheck()`/`detectChanges()` (the app is zoneless: make the field a signal)
- method calls with arguments, globals, arrow functions, regex in templates (the scan's `ANGULAR?` leads list method calls in bindings, interpolation, `@if`/`@for` and `@let`; a call inside a `@for` row re-runs on every change detection: Medium unless cached with `@let` or computed); an expression repeated across bindings in one `@for` row belongs in a `@let` (angular.md)
- nested subscribes; `subscribe()` just to set a property (use `async`/`toSignal`); `BehaviorSubject` for simple state
- empty lifecycle hooks; `any`; import-path violations (relative cross-library imports, missing `@degreed/*` alias, deep imports past the barrel)

## 3. A11y
- **tag:** `A11y` | **scope:** changed `.html`, `.ts` templates
- `(click)` without keyboard handling; `role="button"` on div/span (use `<button>`); missing form labels; placeholder as label; `img` missing alt; icon-only button without accessible name; `da-icon` missing `ariaLabel`
- native `disabled` where `aria-disabled` is needed; focus outline removed without replacement; missing focus trap/restore in dialogs
- `aria-labelledby` pointing to a missing id; `aria-live` inside `@if`; stale ARIA state; `aria-owns` on combobox
- heading order skipped (not a missing `<h1>`: the shell renders it, so routed content starting at `<h2>` is correct)
- bare input/select/textarea instead of Apollo components; touch target under 24x24; drag-and-drop without keyboard alternative; video without captions
- never accept `eslint-disable` on an a11y rule

## 4. Security & Performance
- **tag:** `Security` | **scope:** changed `.ts`
- `innerHTML` without DOMPurify; `bypassSecurityTrust*`; direct DOM manipulation (`document.querySelector`); hardcoded secrets/tokens; sensitive data in `localStorage`; open redirects; unvalidated user input; PII in logs
- `console.*` statements; wildcard imports; routes without lazy loading
- repeated API calls without caching; timers/animation frames inside the Angular zone; missing `debounceTime` on search input

## 5. Code Quality
- **tag:** `Quality` | **scope:** changed `.ts`

Architecture and structure
- business logic in components; god services mixing HTTP + state + UI (see "Services" above: one kind per service, judged on the added lines); service-layer boundary violations; circular dependency risk; duplicate code or reinvented shared utility; presentational components fetching data
- classes over 300 lines or multiple responsibilities (see "Growing big files" above: report the added responsibility, not the whole file); functions over 50 lines; nesting deeper than 3 levels
- missing error handling on async operations; magic numbers; dead code, unused imports, commented-out code; leftover `eslint-disable`; TODO without ticket; unnecessary `ComponentV2`-style version suffixes

One entry point - **fix before merge, Medium, Rule, never a Suggestion; blocks only when the copy decides differently (decision-rules.md)** (fe-workspace PR 5031: a fix added `stopAnyVoiceCall()` next to `stopVoiceCall(flag)` and kept a private copy in a sibling component; the accepted version made `stopVoiceCall()` decide itself and deleted both)
- **No parallel method.** The diff adds a method (or a private wrapper) that does the job an existing method already does, under a near-identical name (`stopAnyVoiceCall` beside `stopVoiceCall`, `saveDraftNow` beside `saveDraft`), or a wrapper whose body only picks an argument for that method. Callers now have two ways to do one thing, and the next caller picks the wrong one: that is how the bug the diff fixes got in. Fix: move the decision into the existing method, change every caller to the one plain call, delete the new method. The scan lists these as `PARALLEL?`.
- **No caller-chosen mode flag.** An added boolean parameter, or added call sites passing a literal `true`/`false`, where the method could read the same fact itself (a signal, a status, a field it already owns). Fix: the method reads the state and the parameter goes; give the replacement call. Not a finding when only the caller knows the fact (a user choice, a route param) or the API is a framework or library one. The scan lists these as `FLAGARG?`.
- **Copies left behind.** When the diff fixes a decision in one place, every private copy of the same decision in this feature and its sibling features is deleted in the same diff and its callers use the fixed method; a copy left in place keeps the old behaviour. Name each copy with `path:line`. When another open PR changes that copy, say so instead of asking for both.
- **The diff stays on the bug.** In a fix, a rewrite of unrelated code (a ternary restyled, a method reordered, a lint error that is already on main) is Low: ask to drop it from this PR.
- One finding per file; it fails Architecture & Quality (decision-rules.md). Owner: Quality (`fe-code-reviewer` or `fe-combined-reviewer`); `fe-impact-analyzer` reports copies left behind in other files.

  ```ts
  // AVOID: two entry points; callers still choose the mode
  public stopVoiceCall(callDisconnectedBeforeConnect = false): void { … }
  public stopAnyVoiceCall(): void { this.stopVoiceCall(!this.callStarted() && this.voice.callInitiated()); }
  // PREFER: one method decides; every caller is this.voiceFacade.stopVoiceCall()
  public stopVoiceCall(): void {
    const isConnecting = !this.callStarted() && this.voice.callInitiated();
    this.voice.stopConversation(isConnecting);
  }
  ```

Comments - **fix before merge, Medium, Rule, never a Suggestion; never blocks the result on its own** (decision-rules.md Decision) (authority: the repo's `kb/repo-instructions/standards/quality.md` Comments section: write a comment only when its absence would cause a mistake; when standards.txt lists it, cite it, and it wins over this text)
- **Work narration, at ANY count (even one comment):** a comment that talks about how the change was made instead of what the code needs: slices, phases or steps of the work ("Slice 1 renders the header… slices 2 and 3"), the brief, plan, spec, ticket or acceptance criteria ("beyond the brief's literal listing", "per the plan", "AC3"), where code came from or used to be ("ported verbatim", "moved from", "previously", "legacy seam"), line numbers in other files (`question-editor.component.ts:117`), or notes to a reviewer ("NOTE: …", "as requested"). Delete it; if a real "why" is inside, keep that one line. The scan lists these as `COMMENT? … work narration`.
- **Restating comments, when a file adds 3 or more comment lines that fail this test:** comments that restate the code, narrate steps, run multi-line, are docblocks on obvious members (an input, a getter, a private predicate, a class named by its own name), run over about 120 characters, or carry ticket numbers or acceptance-criteria tags
- allowed: ONE line explaining a non-obvious trap or "why" (an ordering constraint, a browser quirk, a backend contract). If deleting the comment loses nothing a reader could not get from the name and the code, delete it. A good "why" that runs to 3 lines is trimmed to one, not kept.
- **Never ask to delete a comment that records a contract.** That means a rule other code or another repo relies on, an invariant, or a deliberate non-behaviour ("markdown is deliberately NOT parsed: cells are plain text per the DegreedTable contract", "a site-relative path is linked only when it is the whole cell"). Before filing any comment finding, ask what a later editor would break without it. If the answer names a behaviour, the finding says `trim to: <the rule in one line>` and never "delete". On 2026-12-09 a "too long" finding on PR #5112 made the author delete the `linkifyCell` JSDoc, and the table plain-text contract went with it. Deleting an existing contract comment is itself a finding (Quality, Medium): ask to restore the rule in one line.

  ```ts
  // AVOID: restates the code
  // Set the default tabindex.
  if (!attrs.tabindex) el.setAttribute('tabindex', '-1');
  // PREFER: the one thing the code cannot say
  // Not a tab stop unless the user asks: ngAria would otherwise add a tabindex to every ng-model.
  if (!attrs.tabindex) el.setAttribute('tabindex', '-1');
  ```
- Use the scan's `COMMENT?` leads (narration lines, per-file counts and runs of 3+ consecutive comment lines) as the starting list, open each, and report ONE finding per file listing the worst spots (up to 5 cites, then "N more") with the count. Only comments on lines this diff adds; a comment on an unchanged line is out of scope unless this diff makes it wrong. Do not accept "the comments explain a complex change" as a reason: complexity belongs in names and small functions.

Models
- API/domain shapes are a typed interface in a `.model.ts`; no all-optional shapes (split or make required); no duplicate of an existing model (search first)

Naming - **fix before merge, Medium, Rule, never a Suggestion; never blocks on its own** (sources: Google TypeScript style guide "names must be descriptive"; the angular.dev style guide on event handlers and on following the file's own conventions. When standards.txt lists `quality.md` and it has a `### Naming` section, that section is the authority: cite it, and where it differs from this text it wins)

**Scope:** every name the diff declares (variable, constant, parameter, class field, signal, `input()`/`output()`/`model()`, method, function, class, template `@let` and `@for` alias, test host or fixture), plus every existing name an added line reads as a gate (see "Names the diff relies on" below). Names on lines the diff neither adds nor relies on are out of scope.

**Contract names are exempt from every rule:** a name that a framework or interface contract sets keeps it: `value`/`checked` `model()` on a Signal Forms control (`FormValueControl`/`FormCheckboxControl`), lifecycle hooks (`ngOnInit`), and interface methods (`writeValue`, `transform`). Renaming one breaks the contract.

The rules, each with the replacement the finding must give:

1. **Says what the value means.** Not a generic word: `data`, `res`, `resp`, `response`, `result`, `value`, `val`, `obj`, `item`, `info`, `temp`/`tmp`, `flag`, `list`, `arr`, `stuff`. A template `@for` alias counts: `@for (question of questions())`, not `@for (item of questions())`. Exception: inside a generic helper whose value has no domain meaning (`deepCopy(value)`).
   ```ts
   const data = result.data as { title: string };                  // AVOID
   const programSummary = programResponse.data as { title: string };  // PREFER
   ```
2. **No single letters, no private abbreviations.** A single letter is fine only for a loop index, a template `let i = $index`, or a callback parameter used within about 10 lines (`rows.map(r => r.id)`). No dropped letters or team-only short forms (`cstmrId`, `btnCfg`, `qIdx`); common ones are fine (`id`, `url`, `api`, `http`, `dto`, `html`, `json`, `i18n`, `min`, `max`).
   ```ts
   const r = this.result();             // AVOID (used 20 lines later)
   const quizResult = this.result();    // PREFER
   ```
3. **A boolean reads as a yes/no question:** `is`/`are`/`has`/`can`/`should`/`was`/`did`/`will` + what is true. This is a rule of FORM: a boolean without one of these prefixes fails even when its meaning is accurate (`scoresShown` → `isScoreSectionShown`). It covers every boolean the diff declares: a `signal(true)`, a `: boolean` field, a `computed()` that returns a comparison, a negation or `.some()`/`.has()`, and a template `@let` (`@let scoreOff = … && …` → `isScoreUnavailable`). Not a bare adjective or noun (`expanded`, `overflowing`, `loading`, `waiting`, `maestroStyle`), not verb-first (`useMaestro`, `shows`); `use…` is reserved for hooks and composables. Exception: a public `input()` named like a native HTML attribute (`disabled`, `required`, `readonly`) keeps that name, as does a contract name (above).
   ```ts
   protected readonly expanded = signal(false);     // AVOID
   protected readonly isExpanded = signal(false);   // PREFER
   ```
4. **No type in the name.** No `Signal`, `Subject`, `Observable`, `Array`, `Str`, `Obj` suffixes or prefixes (a domain word like `skillMap` for a lookup is fine) (`allRequiredAnsweredSignal` → `areAllRequiredAnswered`). Exception: the repo's `$` suffix on observables, when the file's neighbours use it.
5. **Functions and methods are verbs for what they do.** A template event handler is named for the action, not the trigger: `saveUserData()`, not `handleClick()`/`onClick()`/`onButtonClick()`. An `onX` named after a domain event (`onMessageSaved`, `onCancel`) is accepted, and so is a `handleKeydown` that only dispatches to well-named actions (angular.dev). Generic verbs alone (`process()`, `handle()`, `doWork()`, `run()`, `update()`) fail.
6. **Test hosts, fixtures and builders are named for the scenario** (`HostWithDisabledInput`, `createQuizWithTwoQuestions()`), not `TestComp`, `Host2` or `mockData`.
7. **Consistent with the file:** casing, prefixes and suffixes follow the neighbouring names. When the file itself breaks rule 3 or 4, new names still follow the rule; existing names are not renamed unless the diff touches them.

**Names the diff relies on count, even when the declaration is unchanged.** When an added or changed line adds, removes or reads a boolean, flag or gate (`@if (… && !useMaestro)`, `[class]="x ? …"`), check what the name says against what it actually gates (several conditions folded into one name, a name that reads like a feature switch but also means "dependency loaded"). A name that hides what the diff depends on is a finding: state what the name says, what it actually gates (list the conditions), and ONE concrete replacement name. It is also the first place to look when the diff removes a gate and a sibling branch stops matching. A name that merely overlaps a neighbour but gates exactly what it says is not a finding.

**How to report** (owner: Quality, `fe-code-reviewer` or `fe-combined-reviewer`; the owner files it, never as a note or suggestion, and no other agent files it):
- Start from the scan's `NAME?` leads, open each name's declaration and uses, and drop the ones an exception covers. Then check the other names the diff declares: the scan only sees declarations on one line.
- ONE finding per file listing every name that fails (up to 8 as `` `old` → `new` `` with the cited line, then "N more"); a misleading gate name gets its own finding.
- ALWAYS give one concrete replacement name, matching the neighbours' style. Cite an ADDED line (the declaration if the diff adds it, else an added line that uses the name, and give the declaration line in the text).
- A public `input()`/`output()` is renamed only if the diff adds it; otherwise name its consumers in the finding. A name that passes rules 1-7 is not a finding. An accurate meaning does not pass a rule of form (rules 1-4): check the form first, then the meaning.

## 6. Test Quality
- **tag:** `Test` | **scope:** changed `.spec.ts` ONLY
- a new test that duplicates an existing one elsewhere in the same spec (Medium); check the full spec file before reporting a test as missing or duplicate
- padded tests: duplicate cases, plumbing-only assertions, `should create`, trivial getter/setter or empty-hook tests, re-testing framework or dependency internals, HTTP passthrough
- prefer few behavior tests over many shallow ones; name the behavior, not the method
- a fix whose only tests assert that a mock was called (`toHaveBeenCalledWith(true)` on a stub) while the method that now makes the decision has no test of its own (Low): ask for one test per case where the decision lives (a service spec with the real service and a stubbed dependency), and component tests that check what the user sees
- `NO_ERRORS_SCHEMA`/`CUSTOM_ELEMENTS_SCHEMA`; `as any` in setup; unmocked `console`; inline service stubs where a shared mock exists
- new public behavior with no test (Quality owns "missing tests"; Test owns quality of existing ones)

## 7. Apollo
- **tag:** `Apollo` | **scope:** changed `.ts`, `.html`, `.scss`
- new Fresco or legacy `dgx-*`/ng-bootstrap usage; raw Angular Material where Apollo has an equivalent; hand-rolled UI where an Apollo component exists; custom button styles instead of `tw-btn-*`
- missing `tw-reset` wrapper; new admin/settings page not following the admin-page template

## 8. Logic
- **tag:** `Logic` | **scope:** changed `.ts`, `.html`
- logic bugs; unhandled edge cases (empty, null, loading, error); race conditions in async flows; wrong RxJS operator for the use case; stale signal/computed reads
- subscription, timer, listener, third-party instance cleanup (single owner); regression risk to consumers of changed exports/inputs/outputs
- **Gate removals:** when the diff removes or loosens a condition around some UI (`@if (… && !flag)`), list every branch that now reaches that UI and check each still has the data, labels, text and fallbacks it needs (empty text, a lazy dependency not loaded, a missing speaker label). Report each branch that does not.
- report only what the changed lines introduce or break; no style or idiom findings

## 9. Simplifier
- **tag:** `Simplify` | **scope:** added lines in changed `.ts`, `.html`
- kind `suggestion` only, max 3; reports nothing when the diff adds almost no code
- **Design smell (one note, never fails a category):** when the diff adds another boolean or branch to a template or component that already has several render paths or many responsibilities, report ONE note for the review's "Follow-up, not for this PR" section naming the simpler shape (one computed render mode, or splitting the row into components). It does not count toward the 3 suggestions.
- early returns, redundant temporaries, repeated calls, branches collapsible to one expression, templates needing a `computed()`; never trivial style or formatting
