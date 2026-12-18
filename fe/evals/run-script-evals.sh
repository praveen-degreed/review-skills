#!/usr/bin/env bash
# Evals for scripts/verify-citations.sh and scripts/lint-review.sh against evals/fixtures.
# Prints PASS/FAIL per case, exits 1 on any failure. No network, no gh.
set -u
here=$(cd "$(dirname "$0")" && pwd)
# A skill's own script wins over the shared one (same rule as install.sh); in a clone the shared ones live in common/scripts.
script() { if [ -f "$here/../scripts/$1" ]; then echo "$here/../scripts/$1"; else echo "$here/../../common/scripts/$1"; fi; }
verify=$(script verify-citations.sh)
lint="$here/../scripts/lint-review.sh"
fx="$here/fixtures/fetch"
rv="$here/fixtures/reviews"
fail=0

# check <name> <expected exit> <expected output substring (or "")> <command...>
check() {
  local name=$1 want_rc=$2 want_out=$3; shift 3
  local out rc
  out=$("$@" 2>&1); rc=$?
  if [ "$rc" = "$want_rc" ] && { [ -z "$want_out" ] || printf '%s' "$out" | grep -qF -- "$want_out"; }; then
    echo "PASS $name"
  else
    echo "FAIL $name (exit $rc, want $want_rc; want output containing: $want_out)"
    printf '%s\n' "$out" | sed 's/^/  /'
    fail=1
  fi
}

S=apps/lxp/src/app/access/audience.service.ts

# verify-citations.sh
check "verify: real line"                         0 "OK $S:11"                 "$verify" "$fx" "$S:11"
check "verify: line range"                        0 "OK $S:20-22"              "$verify" "$fx" "$S:20-22"
check "verify: token near the line"               0 "OK $S:11=MAX_PAGES"       "$verify" "$fx" "$S:11=MAX_PAGES"
check "verify: token far from the line"           1 "MISMATCH $S:19=MAX_PAGES" "$verify" "$fx" "$S:19=MAX_PAGES"
check "verify: mismatch hints the real line"      1 "line(s): 4 12"          "$verify" "$fx" "$S:19=MAX_PAGES"
check "verify: line past end of file"             1 "BAD $S:400"               "$verify" "$fx" "$S:400"
check "verify: file not in the PR"                0 "UNCHECKED apps/lxp/nothing.ts:3" "$verify" "$fx" "apps/lxp/nothing.ts:3"
check "verify: skipped binary"                    1 "UNVERIFIABLE assets/logo.png:1" "$verify" "$fx" "assets/logo.png:1"
check "verify: unique short path resolves"        0 "resolved to apps/lxp/src/app/access/audience.component.ts" "$verify" "$fx" "audience.component.ts:3"
check "verify: ambiguous short path"              1 "ambiguous"                "$verify" "$fx" "audience.service.ts:3"
check "verify: not a number"                      1 "BAD $S:abc"               "$verify" "$fx" "$S:abc"
check "verify: stdin"                             0 "1 ok"                     sh -c "printf '%s\n' '$S:11' | '$verify' '$fx'"
check "verify: --find"                            0 "$S:4:const MAX_PAGES"     "$verify" --find "$fx" "$S" "MAX_PAGES"
check "verify: bad fetch dir"                     2 "usage"                    "$verify" "$here/nope" "x.ts:1"

# lint-review.sh
check "lint: good review"                         0 "PASS lint-review"         "$lint" "$rv/good.md"
check "lint: good review, citations check out"    0 "PASS lint-review"         "$lint" "$rv/good.md" --fetch-dir "$fx"
check "lint: unverified line is posted"           1 "FAIL R4"                  "$lint" "$rv/bad-unverified-line.md"
check "lint: incomplete review with a result"     1 "FAIL R5"                  "$lint" "$rv/bad-incomplete-with-result.md"
check "lint: result disagrees with scoreboard"    1 "FAIL R2"                  "$lint" "$rv/bad-result-mismatch.md"
check "lint: bad finding format"                  1 "FAIL R3"                  "$lint" "$rv/bad-format.md"
check "lint: Suggestion-level label"              1 "Suggestion-level"         "$lint" "$rv/bad-format.md"
check "lint: more than 3 suggestions"             1 "FAIL R6"                  "$lint" "$rv/bad-format.md"
check "lint: cited lines do not exist"            1 "FAIL R8: BAD"             "$lint" "$rv/bad-wrong-line.md" --fetch-dir "$fx"
check "lint: questions open with a question"    0 "PASS lint-review"         "$lint" "$rv/good-questions-open.md"
check "lint: approved with an open question"      1 "FAIL R2: Approved while"  "$lint" "$rv/bad-approved-with-questions.md"
check "lint: questions open over a failed row"    1 "the result is Changes requested" "$lint" "$rv/bad-questions-with-fail.md"
check "lint: footer missing"                     1 "FAIL R13"                 "$lint" "$rv/bad-no-footer.md"
check "lint: coverage line missing"               1 "FAIL R15"                 "$lint" "$rv/bad-no-coverage-line.md"
check "lint: missing coverage can not be approved" 1 "FAIL R15: Missing coverage" "$lint" "$rv/bad-missing-coverage-approved.md"
check "lint: missing coverage, comment-only, passes" 0 "PASS lint-review"       "$lint" "$rv/good-missing-coverage-incomplete.md"
check "lint: template comment after the Coverage line is ignored" 0 "PASS lint-review" "$lint" "$rv/good-coverage-template-comment.md"
check "lint: Suppressed footer line next to the Coverage line passes" 0 "PASS lint-review" "$lint" "$rv/good-suppressed-footer.md" --fetch-dir "$fx"
check "lint: Coverage all <n> with no Agents run line fails" 1 "no 'Agents run:' list" "$lint" "$rv/bad-coverage-no-plan.md"
check "lint: coverage count disagrees with the plan" 1 "FAIL R15: Coverage says all 3" "$lint" "$rv/bad-coverage-count.md"
rk=$(mktemp -d); cp -R "$fx"/. "$rk"/; printf 'RISK medium\nWHY  medium: shared state\nAPPROVE human\n' >"$rk/risk.txt"
rl=$(mktemp -d); cp -R "$fx"/. "$rl"/; printf 'RISK low\nAPPROVE allowed\n' >"$rl/risk.txt"
rh=$(mktemp -d); cp -R "$fx"/. "$rh"/; printf 'RISK high\nWHY  high: auth\nAPPROVE human\n' >"$rh/risk.txt"
check "lint: high risk, ready for human approval"  0 "PASS lint-review"       "$lint" "$rv/risk-ready.md" --fetch-dir "$rh"
check "lint: high risk must not be approved"      1 "FAIL R14: Approved, but risk is high" "$lint" "$rv/risk-approved.md" --fetch-dir "$rh"
check "lint: medium risk may be approved"         0 "PASS lint-review"       "$lint" "$rv/risk-approved.md" --fetch-dir "$rk"
check "lint: medium risk is not ready-for-human"  1 "FAIL R14: Ready for human approval, but risk.txt says medium" "$lint" "$rv/risk-ready.md" --fetch-dir "$rk"
check "lint: low risk may be approved"            0 "PASS lint-review"         "$lint" "$rv/risk-approved.md" --fetch-dir "$rl"
check "lint: low risk is not ready-for-human"     1 "FAIL R14: Ready for human approval, but risk.txt says low" "$lint" "$rv/risk-ready.md" --fetch-dir "$rl"
check "lint: risk line missing"                   1 "no **Risk:** line"        "$lint" "$rv/risk-no-line.md" --fetch-dir "$rk"
check "lint: ready for human with a failed row"   1 "the result is Changes requested" "$lint" "$rv/bad-questions-with-fail.md"
rm -rf "$rk" "$rl" "$rh"
check "lint: missing file"                        2 "usage"                    "$lint" "$rv/none.md"

# review-scan.sh: seeded fixture (a copy is turned into a git checkout so git grep works)
scan_tmp=$(mktemp -d "${TMPDIR:-/tmp/}scan-eval.XXXXXX")
cp -R "$here/fixtures/scan/checkout" "$scan_tmp/checkout"; cp -R "$here/fixtures/scan/fetch" "$scan_tmp/fetch"
( cd "$scan_tmp/checkout" && git init -q . && git add -A && git -c user.email=t@t -c user.name=t commit -qm fx )
scan="$here/../scripts/review-scan.sh"
"$scan" "$scan_tmp/fetch" "$scan_tmp/checkout" >"$scan_tmp/out.txt" 2>&1
S=apps/lxp/feature/seeded.component.ts
check "scan: duplicate symbol found elsewhere"   0 "new 'formatDuration' is also defined at: libs/shared/core/utils/format.utils.ts" cat "$scan_tmp/out.txt"
check "scan: hand-rolled deep clone"             0 "shared util 'getDeepCopy' exists at libs/shared/core/utils/object.utils.ts" cat "$scan_tmp/out.txt"
check "scan: hand-rolled URL encoding"           0 "shared util 'safeEncodeURIComponent'" cat "$scan_tmp/out.txt"
check "scan: magic number"                       0 "$S:19 magic number 5000" cat "$scan_tmp/out.txt"
check "scan: magic numbers capped per file"      0 "more magic numbers in this file" cat "$scan_tmp/out.txt"
check "scan: repeated string"                    0 "string 'pending-review' repeated 3x" cat "$scan_tmp/out.txt"
check "scan: constants home is the existing file" 0 "existing apps/lxp/feature/feature.constants.ts" cat "$scan_tmp/out.txt"
check "scan: nearby utils not imported"          0 "feature.utils.ts (NOT imported by $S)" cat "$scan_tmp/out.txt"
check "scan: long method"                        0 "veryLongMethod() is 61 lines" cat "$scan_tmp/out.txt"
check "scan: innerHTML"                          0 "XSS sink" cat "$scan_tmp/out.txt"
check "scan: insecure http url"                  0 "insecure http URL" cat "$scan_tmp/out.txt"
check "scan: console output"                     0 "console output" cat "$scan_tmp/out.txt"
check "scan: exported type in a component file"  0 "exported interface SeededRow is declared in a component file" cat "$scan_tmp/out.txt"
check "scan: big pure function in a component file" 0 "module-level pure function buildRowLabel() is 13 lines" cat "$scan_tmp/out.txt"
check "scan: util imports a component (wrong direction)" 0 "placement.utils.ts:1 util file imports from a component file (./seeded.component)" cat "$scan_tmp/out.txt"
check "scan: mostly existing long method is not a lead"   1 "" grep -E "^(HELPER|PLACE)\? .*legacy.service" "$scan_tmp/out.txt"
check "scan: helper lead says how much is added"          0 "veryLongMethod() is 61 lines (61 added)" cat "$scan_tmp/out.txt"
check "scan: lines are verifiable citations"     0 "OK $S:26" "$verify" "$scan_tmp/fetch" "$S:26=innerHTML"
N=apps/lxp/feature/naming.component.ts
check "scan: boolean that is not a question"     0 "NAME? $N:4 \`expanded\` boolean" cat "$scan_tmp/out.txt"
check "scan: boolean typed field"                0 "NAME? $N:8 \`loading\` boolean" cat "$scan_tmp/out.txt"
check "scan: type word in a name"                0 "NAME? $N:7 \`answersSignal\` type word" cat "$scan_tmp/out.txt"
check "scan: handler named for the trigger"      0 "NAME? $N:11 \`onClick\`" cat "$scan_tmp/out.txt"
check "scan: generic local name"                 0 "NAME? $N:12 \`data\` generic word" cat "$scan_tmp/out.txt"
check "scan: single letter outside a loop"       0 "NAME? $N:13 \`r\` single letter" cat "$scan_tmp/out.txt"
check "scan: generic test host"                  0 "naming.component.spec.ts:1 \`TestHostComponent\`" cat "$scan_tmp/out.txt"
check "scan: generic fixture name"               0 "naming.component.spec.ts:3 \`mockData\`" cat "$scan_tmp/out.txt"
check "scan: good names are not leads"           1 "" grep -E "NAME\\? .*\`(isOpen|disabled|items\\$|saveAnswers|onMessageSaved|i|svg|QuizHostWithTwoQuestions|quizWithTwoQuestions)\`" "$scan_tmp/out.txt"
check "scan: svg attribute in a template is not a name" 1 "" grep -E "NAME\\? .*\`d\`" "$scan_tmp/out.txt"
check "scan: narration about slices"             0 "COMMENT? $N:20 work narration (slices" cat "$scan_tmp/out.txt"
check "scan: narration about ported code"        0 "COMMENT? $N:21 work narration (where the code came from" cat "$scan_tmp/out.txt"
check "scan: 'exported' and a domain step are not narration" 1 "" grep -E "COMMENT\\? $N:(22|23) work narration" "$scan_tmp/out.txt"
G=apps/lxp/feature/naming-gates.component
check "scan: multi-line boolean computed()"      0 "NAME? $G.ts:2 \`scoreUnavailable\` boolean computed()" cat "$scan_tmp/out.txt"
check "scan: one-line boolean computed()"        0 "NAME? $G.ts:7 \`scoresShown\` boolean computed()" cat "$scan_tmp/out.txt"
check "scan: computed<boolean>"                  0 "NAME? $G.ts:8 \`locked\` boolean computed()" cat "$scan_tmp/out.txt"
check "scan: boolean @let"                       0 "NAME? $G.html:1 \`scoreOff\` boolean @let" cat "$scan_tmp/out.txt"
check "scan: generic @for alias"                 0 "NAME? $G.html:4 \`item\` generic word" cat "$scan_tmp/out.txt"
check "scan: generic @let"                       0 "NAME? $G.html:6 \`data\` generic word" cat "$scan_tmp/out.txt"
check "scan: non-boolean computed, contract names and good gates are not leads" 1 "" grep -E "NAME\\? .*naming-gates.*\`(headline|isScoreUnavailable|fallbackTitle|value|checked|pageCount|total|isLocked|title|question)\`" "$scan_tmp/out.txt"
check "scan: multi-line boolean @let"            0 "NAME? apps/lxp/feature/naming-let.component.html:1 \`scoreOff\` boolean @let" cat "$scan_tmp/out.txt"
check "scan: multi-line non-boolean @let is not a lead" 1 "" grep -E "NAME\\? .*naming-let.*\`heading\`" "$scan_tmp/out.txt"
check "scan: .some() with a callback is a boolean" 0 "NAME? apps/lxp/feature/naming-find.component.ts:9 \`answered\` boolean computed()" cat "$scan_tmp/out.txt"
check "scan: .find() callback and block body are not booleans" 1 "" grep -E "NAME\\? .*naming-find.*\`(selectedLevel|selectedLevelName)\`" "$scan_tmp/out.txt"
check "scan: big file the PR grows"               0 "GROW? apps/lxp/feature/big.component.ts:1 321 lines, 25 added; file does: http(24) mapping(1) state(295); added lines do: http(24)" cat "$scan_tmp/out.txt"
check "scan: new big file without a head copy"   0 "GROW? apps/lxp/feature/new-big.service.ts:1 new file, 310 lines, 310 added" cat "$scan_tmp/out.txt"
check "scan: big file grown by a few lines is not a lead" 1 "" grep -E "^GROW\\? .*small-growth" "$scan_tmp/out.txt"
V=apps/lxp/conversation/conversation-state.service.ts
check "scan: toast and navigation in a state service" 0 "SERVICE? $V:12 UI side effect (toast, dialog or navigation) in a service that also does http state" cat "$scan_tmp/out.txt"
check "scan: UI lead lists the other added lines" 0 "(also :18 :19)" cat "$scan_tmp/out.txt"
check "scan: HTTP client in a state holder"       0 "SERVICE? $V:11 HTTP client in a state holder" cat "$scan_tmp/out.txt"
check "scan: service subscribes itself"           0 "SERVICE? $V:17 service subscribes itself" cat "$scan_tmp/out.txt"
check "scan: service takes a component instance"  0 "SERVICE? $V:23 service takes a component instance" cat "$scan_tmp/out.txt"
check "scan: a plain API service is not a lead"   1 "" grep -E "^SERVICE\\? .*conversation-api" "$scan_tmp/out.txt"
check "scan: a component is not a SERVICE lead"   1 "" grep -E "^SERVICE\\? .*\\.component\\.ts" "$scan_tmp/out.txt"
check "scan: setTimeout waiting for focus"        0 "ANGULAR? apps/lxp/conversation/focus-wait.component.ts:7 setTimeout used to wait for rendering" cat "$scan_tmp/out.txt"
check "scan: a polling setTimeout is not a render wait" 1 "" grep -E "ANGULAR\\? .*focus-wait.component.ts:12 setTimeout" "$scan_tmp/out.txt"
check "scan: zero-delay timer in a service is not a render wait" 1 "" grep -E "ANGULAR\\? .*new-big.service.ts:.* setTimeout" "$scan_tmp/out.txt"
E=apps/lxp/voice
check "scan: method added next to a near-identical one" 0 "PARALLEL? $E/voice-facade.service.ts:8 \`stopAnyVoiceCall\` added next to \`stopVoiceCall\` (:4)" cat "$scan_tmp/out.txt"
check "scan: private wrapper that picks the argument"   0 "PARALLEL? $E/check-in.component.ts:8 \`stopAnyVoiceCall\` wraps \`stopVoiceCall\` (called at :9)" cat "$scan_tmp/out.txt"
check "scan: literal flags at call sites, one lead"     0 "FLAGARG? $E/check-in.component.ts:9 \`stopVoiceCall(true|false)\` literal flag at the call site (also :13)" cat "$scan_tmp/out.txt"
check "scan: added boolean parameter"                   0 "FLAGARG? $E/check-in.component.ts:15 \`endCall\` takes a boolean parameter" cat "$scan_tmp/out.txt"
check "scan: one method that decides itself is not a lead" 1 "" grep -E "^(PARALLEL|FLAGARG)\\? .*clean-facade" "$scan_tmp/out.txt"
check "scan: no checkout still runs"            0 "no checkout: not scanned" "$scan" "$scan_tmp/fetch"
check "scan: bad fetch dir"                      1 "usage" "$scan" "$here/nope"
rm -rf "$scan_tmp"

# split-pr.sh: PR-level simplifier file selection
sp_tmp=$(mktemp -d "${TMPDIR:-/tmp/}split-eval.XXXXXX")
split="$here/../scripts/split-pr.sh"
mkstats() { # <dir> then "path adds dels" triples on stdin
  mkdir -p "$1"; : >"$1/stats.txt"; : >"$1/pr.diff"
  while read -r p a d; do
    printf '%s\t+%s\t-%s\toffset 1\n' "$p" "$a" "$d" >>"$1/stats.txt"
    printf 'diff --git a/%s b/%s\n--- a/%s\n+++ b/%s\n@@ -1,1 +1,1 @@\n+x\n' "$p" "$p" "$p" "$p" >>"$1/pr.diff"
  done
}
mkstats "$sp_tmp/a" <<'EOF2'
libs/a/big.service.ts 200 10
libs/a/mid.component.ts 120 5
libs/a/mid.component.html 90 0
libs/a/small.component.ts 10 0
libs/a/big.service.spec.ts 300 0
libs/a/notes.md 500 0
EOF2
"$split" "$sp_tmp/a" >"$sp_tmp/a.out" 2>&1
check "split: simplifier gets the largest added code files" 0 "Simplify: 3 file(s)" cat "$sp_tmp/a.out"
check "split: biggest first"                               0 "libs/a/big.service.ts" head -1 "$sp_tmp/a/units/simplify-files.txt"
check "split: specs, docs and tiny files are excluded"     1 "" grep -E 'spec|notes.md|small' "$sp_tmp/a/units/simplify-files.txt"
mkstats "$sp_tmp/b" <<'EOF2'
libs/a/big.service.ts 60 900
libs/a/mid.component.ts 40 700
EOF2
"$split" "$sp_tmp/b" >"$sp_tmp/b.out" 2>&1
check "split: deletion-heavy PR skips the simplifier"      0 "Simplify: 0 file(s)" cat "$sp_tmp/b.out"
mkstats "$sp_tmp/c" <<'EOF2'
libs/a/tiny.component.ts 12 0
EOF2
"$split" "$sp_tmp/c" >"$sp_tmp/c.out" 2>&1
check "split: PR adding under 30 lines skips the simplifier" 0 "Simplify: 0 file(s)" cat "$sp_tmp/c.out"
rm -rf "$sp_tmp"

# ci-failures.sh and the CI lint rules (fixture: a real failed Jest step from a GitHub Actions log)
ci=$(script ci-failures.sh)
ci_tmp=$(mktemp -d "${TMPDIR:-/tmp/}ci-eval.XXXXXX")
cp -R "$here/fixtures/ci/fetch" "$ci_tmp/f"
"$ci" "$ci_tmp/f" --log "$here/fixtures/ci/jest-fail.log" --check "Build and Verify - Angular X" >"$ci_tmp/out.txt" 2>&1
SPEC=apps/lxp/src/app/maestro-studio/components/coach-builder-share/coach-builder-share.component.spec.ts
check "ci: names the failing spec and that the PR changes it" 0 "FAILING-SPEC $SPEC IN-PR" cat "$ci_tmp/out.txt"
check "ci: names the failing test"                         0 "audience model › renders the ReBAC audience access UI" cat "$ci_tmp/out.txt"
check "ci: excerpt shows the assertion"                    0 "expect(received).toBeNull()" cat "$ci_tmp/out.txt"
check "ci: excerpt shows the failing line"                 0 "> 162 |" cat "$ci_tmp/out.txt"
check "ci: excerpt stops at the next suite"                1 "" grep -E "^  *PASS " "$ci_tmp/out.txt"
check "ci: console noise is not a failing test"            1 "" grep -E "FAILING-TEST.*(NG0950|Console)" "$ci_tmp/out.txt"
check "ci: writes ci-failures.txt"                         0 "FAILING-SPEC" cat "$ci_tmp/f/ci-failures.txt"
rm -rf "$ci_tmp/g"; mkdir -p "$ci_tmp/g"; printf 'apps/other.ts\n' >"$ci_tmp/g/files.txt"; cp "$here/fixtures/ci/fetch/checks.txt" "$ci_tmp/g/"; echo '{}' >"$ci_tmp/g/meta.json"
"$ci" "$ci_tmp/g" --log "$here/fixtures/ci/jest-fail.log" --check "Build and Verify - Angular X" >"$ci_tmp/g.out" 2>&1
check "ci: a failing spec the PR does not change"          0 "(not in this PR's files)" cat "$ci_tmp/g.out"
rm -rf "$ci_tmp/h"; mkdir -p "$ci_tmp/h"; : >"$ci_tmp/h/checks.txt"
check "ci: no failing checks"                              0 "no failing checks" "$ci" "$ci_tmp/h"
rm -rf "$ci_tmp/i"; mkdir -p "$ci_tmp/i"; printf 'LXP.Web.AngularX.PR\tfail\t16m\thttps://dev.azure.com/x/_build/results?buildId=1\n' >"$ci_tmp/i/checks.txt"
check "ci: a check outside GitHub is not readable here"    0 "not readable here" "$ci" "$ci_tmp/i"
check "ci: bad directory"                                  2 "usage" "$ci" "$here/nope"
check "lint: CI line says green while checks are red"      1 "FAIL R9" "$lint" "$rv/ci-green-while-red.md" --fetch-dir "$ci_tmp/f"
check "lint: failing spec the PR changes is never named"   1 "FAIL R10" "$lint" "$rv/ci-red-spec-unnamed.md" --fetch-dir "$ci_tmp/f"
check "lint: red CI with the failing spec named"           0 "PASS lint-review" "$lint" "$rv/ci-red-named.md" --fetch-dir "$ci_tmp/f"
check "lint: ci-failures.sh not run is a warning"          0 "WARN R10" "$lint" "$rv/ci-red-named.md" --fetch-dir "$here/fixtures/ci/fetch"
rm -rf "$ci_tmp"

# check-report.sh: did the agent read what it judged
cr="$here/../scripts/check-report.sh"
crf="$here/fixtures/check-report/fetch"
crr="$here/fixtures/check-report/reports"
crun() { "$cr" "$crf" --agent "$1" --passes "$2" <"$crr/$3"; }
check "report: --required lists the standards for the passes" 0 "standards/angular.md" "$cr" "$crf" --required --passes "Quality"
check "report: --required skips other passes' standards"     0 "standards/testing.md" "$cr" "$crf" --required --passes "Test"
if [ -n "$("$cr" "$crf" --required --passes "A11y")" ]; then echo "FAIL report: --required printed standards for a pass with none"; fail=1; else echo "PASS report: --required prints nothing for a pass with no standard"; fi
check "report: whole and covering ranges pass"          0 "check-report: PASS fe-code-reviewer" crun fe-code-reviewer "Quality" good.txt
check "report: bare paths count as read whole"         0 "check-report: PASS fe-code-reviewer" crun fe-code-reviewer "Quality" bare-paths.txt
check "report: a diff-only entry is not opened"         2 "MISSING-FILE app/big.service.ts (450 lines): diff or grep only" crun fe-code-reviewer "Quality" diff-only.txt
check "report: big-file ranges must cover added lines"  2 "MISSING-FILE app/big.service.ts (450 lines): ranges miss 3 added line(s): 400,401,402" crun fe-code-reviewer "Quality" partial.txt
check "report: a small file read in part"               2 "MISSING-FILE app/small.component.ts (60 lines): ranges cover 30 of 60 lines" crun fe-code-reviewer "Quality" partial.txt
check "report: follow-up names the hunks to read"       2 "head/app/big.service.ts in ranges covering the added lines 100-105, 400-402" crun fe-code-reviewer "Quality" partial.txt
check "report: a standard it says it did not open"      2 "MISSING-STD kb/repo-instructions/standards/quality.md" crun fe-code-reviewer "Quality" std-not-opened.txt
check "report: a standard for another pass is not required" 1 "" sh -c "\"$cr\" \"$crf\" --agent fe-code-reviewer --passes Quality <\"$crr/std-not-opened.txt\" | grep testing.md"
check "report: Reuse checked is required for the code reviewer" 2 "MISSING-LINE Reuse checked" crun fe-code-reviewer "Quality" std-not-opened.txt
check "report: the test analyzer is checked on specs"   0 "check-report: PASS fe-test-analyzer" crun fe-test-analyzer "Test" test-good.txt
check "report: logic reviewer needs no Reuse line"      0 "check-report: PASS fe-logic-reviewer" crun fe-logic-reviewer "Logic" good.txt
check "report: bad usage"                               1 "usage" "$cr" "$here/nope" --agent x

# fetch-pr.sh --local: a throwaway repo with a base commit, then a committed, an unstaged and an untracked change.
fetch=$(script fetch-pr.sh); cleanup=$(script cleanup-pr.sh)
lr=$(mktemp -d "${TMPDIR:-/tmp/}evals-local.XXXXXX")
( cd "$lr" && git init -q -b main && git config user.email e@x && git config user.name e \
  && printf 'a\nb\n' >keep.ts && printf 'x\n' >gone.ts && git add . && git commit -qm base && git branch base \
  && git switch -qc feat && printf 'a\nB\n' >keep.ts && git rm -q gone.ts && git commit -qm change \
  && printf 'c\n' >>keep.ts && printf 'new\n' >added.ts )
ld=$(cd "$lr" && "$fetch" --local base 2>/dev/null | head -1)
check "local: fetch dir name"                   0 "review-pr-local." echo "$ld"
check "local: committed, unstaged and untracked files listed" 0 "added.ts" sh -c "sort \"$ld/files.txt\" | tr '\n' ' '"
check "local: deleted file listed"              0 "gone.ts" cat "$ld/files.txt"
check "local: meta marks local"                 0 '"local": true' cat "$ld/meta.json"
check "local: stats count working-tree lines"   0 "keep.ts	+2	-1" cat "$ld/stats.txt"
check "local: head has the working-tree file"   0 "c" cat "$ld/head/keep.ts"
check "local: untracked file in the diff"       0 "+++ b/added.ts" cat "$ld/pr.diff"
check "local: no checks.txt and no pr-ref.txt"  1 "" sh -c "ls \"$ld/checks.txt\" \"$ld/pr-ref.txt\" 2>/dev/null | grep ."
check "local: cleanup accepts the local dir"    0 "removed" "$cleanup" "$ld"
check "local: no changes is an error"           1 "no changes against feat" sh -c "cd \"$lr\" && git add -A && git commit -qm wip && \"$fetch\" --local feat"
check "local: unknown base is an error"         1 "unknown base: nope" sh -c "cd \"$lr\" && \"$fetch\" --local nope"
check "local: outside git is an error"          1 "inside a git checkout" sh -c "cd / && \"$fetch\" --local"
rm -rf "$lr"

# triage.sh --fetch-dir reads the counts and paths itself (the orchestrator used to pipe them and often did not)
triage="$here/../scripts/triage.sh"
td=$(mktemp -d)
printf '%s\n' libs/a/src/card.component.ts libs/a/src/card.component.html libs/a/src/card.component.spec.ts >"$td/files.txt"
printf '{"additions":250,"deletions":10,"changedFiles":3}\n' >"$td/meta.json"
check "triage: fetch dir gives a plan, not FULL"  0 "PLAN: typical PR"         "$triage" --fetch-dir "$td"
check "triage: fetch dir reads the counts"        0 "(3 files, ~250 LOC)"      "$triage" --fetch-dir "$td"
check "triage: plain component change routes no impact" 0 "fe-code-reviewer"   "$triage" --fetch-dir "$td"
if "$triage" --fetch-dir "$td" | grep -q "^Agents:.*fe-impact-analyzer"; then echo "FAIL triage: plain component routed impact"; fail=1; else echo "PASS triage: plain component does not route impact"; fi
printf 'diff --git a/libs/a/src/card.component.ts b/libs/a/src/card.component.ts\n+const MAX_ATTACHMENTS = 3;\n' >"$td/pr.diff"
check "triage: attachment limit in the diff routes impact (PR 4949)" 0 "fe-impact-analyzer" "$triage" --fetch-dir "$td"
printf 'diff --git a/libs/a/src/card.component.ts b/libs/a/src/card.component.ts\n-const DENIAL_REASON = "a";\n+const DENIAL_REASON = "b";\n' >"$td/pr.diff"
check "triage: protocol constant in the diff routes impact (PR 4972)" 0 "cross-repo-contract" "$triage" --fetch-dir "$td"
rm "$td/pr.diff"
printf '%s\n' libs/a/src/prompt-input.constants.ts >>"$td/files.txt"
check "triage: a constants file routes impact"      0 "fe-impact-analyzer"      "$triage" --fetch-dir "$td"
rm "$td/meta.json"
check "triage: fetch dir without meta fails open" 0 "FULL: all agents"         "$triage" --fetch-dir "$td"
rm -rf "$td"

exit $fail
