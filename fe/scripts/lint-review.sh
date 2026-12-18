#!/usr/bin/env bash
# Lint a drafted review.md before it is posted. No model, no gh. Read-only.
#
# Usage: lint-review.sh <review.md> [--fetch-dir DIR]
# With --fetch-dir every `path:line` cited in Things to address is checked against the PR head
# (scripts/verify-citations.sh).
#
# FAIL = fix before posting. WARN = judge it. Exit 1 on any FAIL.
#   R1  exactly one "**Review result:** Approved|Changes requested|Questions open", unless the review is incomplete (R5)
#   R2  the result agrees with the Scoreboard: Approved only with no 🔴 Fail; Changes requested only with one;
#       Questions open only with a non-empty "### Questions before merge" section, and that section only with it
#   R3  every finding is "- `path:line` - **Sev** - Rule - text" (Suggestion belongs in Suggestions)
#   R4  no finding admits an unverified line ("not re-opened", "diff offset", "as the agents reported")
#   R5  an incomplete review (Not verified says "not completed") carries no result line
#   R6  at most 3 suggestions
#   R7  Scoreboard table and "**Not verified:**" line are present
#   R8  (--fetch-dir) every cited line exists in the PR head
#   R9  (--fetch-dir) failing checks (checks.txt) never read as "green" or "no failing" in the CI line
#   R10 (--fetch-dir) every failing spec that ci-failures.sh marks IN-PR is named in the review
#   R11 (--fetch-dir, WARN) a cited line is unchanged context this PR did not add: drop the finding, re-cite the
#       added line, or say the diff makes that line wrong
#   R12 (--fetch-dir, WARN) the PR head moved since fetch-pr.sh ran: the findings may describe fixed or changed
#       code; re-run the scan on the new head and re-check every finding that cites a changed file
#       (skipped without gh, without pr-ref.txt/meta.json, or with LINT_NO_HEAD_CHECK=1)
#   R13 the footer "(review-prs skill)" is present: the next run tells the skill's reviews from a person's by it
#   R14 (--fetch-dir, when risk.txt exists) Approved only when RISK is low or medium; Ready for human approval only when it is
#       high (a raised tier is written to risk.txt); the review has a **Risk:** line
#   R15 one "Coverage: all <n> selected reviewers ran" or "Missing coverage: <agents> (skipped or failed)" line; with
#       missing coverage the review is incomplete: comment-only, no result line, Not verified says "not completed";
#       "all <n>" must match the triage plan's "Agents run:" list when it has one
set -u
here=$(cd "$(dirname "$0")" && pwd)
# installed: next to this script; in a clone of review-skills: common/scripts
verify="$here/verify-citations.sh"; [ -f "$verify" ] || verify="$here/../../common/scripts/verify-citations.sh"
die() { echo "lint-review: $*" >&2; exit 2; }

file="" fetch=""
while [ $# -gt 0 ]; do
  case $1 in
    --fetch-dir) fetch=${2:-}; shift ;;
    *) file=$1 ;;
  esac
  shift
done
[ -n "$file" ] && [ -f "$file" ] || die "usage: lint-review.sh <review.md> [--fetch-dir DIR]"

fails=0
fail() { echo "FAIL $1: $2"; fails=$((fails + 1)); }
warn() { echo "WARN $1: $2"; }

# Sections
things=$(awk '/^### Things to address/ { on = 1; next } /^### / { on = 0 } on' "$file")
suggest=$(awk '/^### Suggestions/ { on = 1; next } /^### / || /^\*\*/ || /^<details>/ { on = 0 } on' "$file")
verified=$(grep -i '^\*\*Not verified' "$file" || true)

# R7
grep -q '^### Scoreboard' "$file" && grep -q '^| Category | Status | To address |' "$file" || fail R7 "Scoreboard table (| Category | Status | To address |) is missing"
[ -n "$verified" ] || fail R7 "**Not verified:** line is missing (write \"none\" when nothing is unverified)"

# R1 / R5 / R2
results=$(grep -E '^\*\*Review result:\*\*' "$file" || true)
nres=$(printf '%s' "$results" | grep -c . || true)
incomplete=0
printf '%s' "$verified" | grep -qi 'not completed' && incomplete=1
if [ "$incomplete" = 1 ]; then
  [ "$nres" = 0 ] || fail R5 "Not verified says \"not completed\" but a Review result line is present: an incomplete review is comment-only with no result"
else
  if [ "$nres" != 1 ]; then
    fail R1 "expected exactly one **Review result:** line, found $nres"
  else
    result=$(printf '%s' "$results" | sed -E 's/^\*\*Review result:\*\* *//; s/[[:space:]]+$//')
    case $result in
      Approved | "Changes requested" | "Questions open" | "Ready for human approval") ;;
      *) fail R1 "Review result must be exactly Approved, Changes requested, Questions open or Ready for human approval, got: $result" ;;
    esac
    nfail=$(grep -c '^| .*🔴 Fail' "$file" || true)
    nq=$(awk '/^### Questions before merge/ { on = 1; next } /^### / || /^\*\*/ || /^<details>/ { on = 0 } on && /^(- |[0-9]+\. )/' "$file" | grep -c . || true)
    [ "$result" = "Questions open" ] && [ "$nfail" -gt 0 ] && fail R2 "Questions open but the Scoreboard has $nfail 🔴 Fail row(s): the result is Changes requested"
    [ "$result" = "Questions open" ] && [ "$nq" = 0 ] && fail R2 "Questions open but there is no question under ### Questions before merge"
    [ "$result" = Approved ] && [ "$nq" -gt 0 ] && fail R2 "Approved while ### Questions before merge lists $nq question(s): post Questions open (--comment)"
    [ "$result" = Approved ] && [ "$nfail" -gt 0 ] && fail R2 "Approved but the Scoreboard has $nfail 🔴 Fail row(s)"
    [ "$result" = "Changes requested" ] && [ "$nfail" = 0 ] && fail R2 "Changes requested but no Scoreboard row is 🔴 Fail"
    [ "$result" = "Ready for human approval" ] && [ "$nfail" -gt 0 ] && fail R2 "Ready for human approval but the Scoreboard has $nfail 🔴 Fail row(s): the result is Changes requested"
    [ "$result" = "Ready for human approval" ] && [ "$nq" -gt 0 ] && fail R2 "Ready for human approval while questions are open: the result is Questions open"
    risk=""; [ -n "$fetch" ] && [ -f "$fetch/risk.txt" ] && risk=$(sed -n 's/^RISK //p' "$fetch/risk.txt" | head -1)
    if [ -n "$risk" ]; then
      grep -q '^\*\*Risk:\*\*' "$file" || fail R14 "risk.txt says $risk but the review has no **Risk:** line"
      [ "$result" = Approved ] && [ "$risk" != low ] && [ "$risk" != medium ] && fail R14 "Approved, but risk is $risk: this skill approves only low and medium risk; post Ready for human approval (--comment)"
      [ "$result" = "Ready for human approval" ] && [ "$risk" != high ] && fail R14 "Ready for human approval, but risk.txt says $risk: post Approved, or write the raised tier and its reason to risk.txt"
    fi
  fi
fi

# R13
grep -qF '(review-prs skill)' "$file" || fail R13 "footer missing: end with the template's '🤖 AI-assisted review (review-prs skill)...' line, so later runs can tell this review from a person's"

# R15 (all <n> must match the plan's Agents run list; no list = fail; a trailing <!-- comment --> from the template is ignored)
cov=$(sed 's/ *<!--.*-->[[:space:]]*$//' "$file" | grep -E '^(Coverage: all [0-9]+ selected reviewers ran|Missing coverage: .+ \(skipped or failed\))$' || true)
if [ "$(printf '%s' "$cov" | grep -c .)" != 1 ]; then
  fail R15 "expected exactly one 'Coverage: all <n> selected reviewers ran' or 'Missing coverage: <agents> (skipped or failed)' line"
else
  case $cov in
    Missing*) # the one allowed outcome: comment-only, no result line, Not verified says "not completed" (R5 checks the rest)
      { [ "$incomplete" = 1 ] && [ "$nres" = 0 ]; } || fail R15 "Missing coverage: the review is incomplete, so post --comment with no **Review result:** line and say \"not completed\" in **Not verified:** (never Approved, Ready for human approval or Changes requested)" ;;
    *) listed=$(grep -m1 'Agents run:' "$file" | sed 's/.*Agents run: *//; s/ *|.*//')
       want=${cov//[!0-9]/}
       if [ -z "$listed" ]; then
         fail R15 "Coverage says all $want reviewers ran but the triage plan has no 'Agents run:' list to check it against"
       elif [ "$(printf '%s' "$listed" | tr ',' '\n' | grep -c '[^[:space:]]')" != "$want" ]; then
         fail R15 "Coverage says all $want reviewers ran but the triage plan's Agents run lists: $listed"
       fi ;;
  esac
fi

# R3: top-level bullets under Things to address
n=0
while IFS= read -r line; do
  case $line in "- "*) ;; *) continue ;; esac
  n=$((n + 1))
  head=${line%% - \*\*[CHML]*}
  if ! printf '%s' "$line" | grep -qE ' - \*\*(Critical|High|Medium|Low)\*\* - (Rule|Suggestion) - ' || ! printf '%s' "$head" | grep -q '`[^`][^`]*`'; then
    fail R3 "bad finding format, want: - \`path:line\` - **Severity** - Rule - text: $(printf '%s' "$line" | cut -c1-120)"
  elif printf '%s' "$line" | grep -qE '\*\* - Suggestion - '; then
    fail R3 "a Suggestion is under Things to address (move it to Suggestions): $(printf '%s' "$line" | cut -c1-100)"
  elif ! printf '%s' "$head" | grep -qE '`[^`]*:[0-9]+'; then
    warn R3 "no line number (fine only for a file-level finding): $(printf '%s' "$line" | cut -c1-100)"
  fi
done <<EOF
$things
EOF

# R4
bad=$(grep -n -i -E 'not re-?opened|did not re-?open|without a re-?open|diff offsets?|offset [0-9]+|as the agents? reported|line not verified|unverified line' "$file" || true)
[ -z "$bad" ] || fail R4 "a finding or note admits an unverified line (verify it with scripts/verify-citations.sh, or drop it and list it under Not verified): $(printf '%s' "$bad" | head -1 | cut -c1-140)"

# R6
ns=$(printf '%s\n' "$suggest" | grep -c '^- ' || true)
[ "$ns" -le 3 ] || fail R6 "$ns suggestions, the cap is 3"

# R8
if [ -n "$fetch" ]; then
  cites=$(printf '%s\n' "$things" | awk '/^- / { i = index($0, " - **"); h = (i ? substr($0, 1, i) : $0); while (match(h, /`[^`]+`/)) { c = substr(h, RSTART + 1, RLENGTH - 2); if (c ~ /:[0-9]+(-[0-9]+)?$/) print c; h = substr(h, RSTART + RLENGTH) } }')
  if [ -n "$cites" ]; then
    # --added (the R11 check: is the cited line one this PR added?) needs pr.diff; without it, check the lines only
    if [ -f "$fetch/pr.diff" ]; then added=--added; else added=; warn R11 "no pr.diff in the fetch dir: did not check that cited lines were added by this PR"; fi
    out=$(printf '%s\n' "$cites" | "$verify" $added "$fetch" 2>&1); rc=$?
    if [ "$rc" -ne 0 ]; then
      bad=$(printf '%s\n' "$out" | grep -E '^(BAD|MISMATCH|UNVERIFIABLE)')
      if [ -n "$bad" ]; then printf '%s\n' "$bad" | while IFS= read -r l; do echo "FAIL R8: $l"; done
      else echo "FAIL R8: verify-citations.sh failed: $(printf '%s' "$out" | head -1 | cut -c1-140)"; fi
      fails=$((fails + 1))
    fi
    printf '%s\n' "$out" | grep -E '^CONTEXT' | head -8 | while IFS= read -r l; do echo "WARN R11: $l"; done
  fi
fi

# R9 / R10
if [ -n "$fetch" ] && [ -s "$fetch/checks.txt" ]; then
  ciline=$(grep -i '^\*\*CI' "$file" | head -1)
  if [ -z "$ciline" ]; then
    fail R9 "checks.txt lists failing checks but the review has no **CI:** line"
  elif printf '%s' "$ciline" | grep -qiE 'green|no failing|all pass|passing'; then
    fail R9 "checks.txt lists failing checks but the CI line says it is green: $(printf '%s' "$ciline" | cut -c1-120)"
  fi
  if [ -f "$fetch/ci-failures.txt" ]; then
    grep '^FAILING-SPEC .* IN-PR$' "$fetch/ci-failures.txt" | sed -E 's/^FAILING-SPEC //; s/ IN-PR$//' | while IFS= read -r spec; do
      grep -qF -- "$spec" "$file" || echo "FAIL R10: CI shows a failing spec this PR changes, and the review never names it: $spec"
    done | tee "$fetch/.r10.tmp"
    [ -s "$fetch/.r10.tmp" ] && fails=$((fails + 1))
    rm -f "$fetch/.r10.tmp"
  else
    warn R10 "checks.txt lists failing checks but ci-failures.sh has not been run (no ci-failures.txt): run it so the cause can be named"
  fi
fi

# R12: the head moved since the fetch (a stale review lists fixed items and misses new ones)
if [ -n "$fetch" ] && [ -z "${LINT_NO_HEAD_CHECK:-}" ] && [ -f "$fetch/pr-ref.txt" ] && [ -f "$fetch/meta.json" ] && command -v gh >/dev/null 2>&1 && command -v jq >/dev/null 2>&1; then
  read -r ref_repo ref_pr <"$fetch/pr-ref.txt"
  head_then=$(jq -r '.headRefOid // empty' "$fetch/meta.json" 2>/dev/null)
  head_now=$(gh pr view "$ref_pr" --repo "$ref_repo" --json headRefOid --jq .headRefOid 2>/dev/null || true)
  if [ -n "$head_then" ] && [ -n "$head_now" ] && [ "$head_then" != "$head_now" ]; then
    warn R12 "the PR head moved since the fetch (fetched ${head_then:0:9}, now ${head_now:0:9}): re-run fetch-pr.sh and review-scan.sh, re-check each finding that cites a changed file, drop what is fixed, then lint again"
  fi
fi

if [ "$fails" -eq 0 ]; then echo "PASS lint-review: $n finding(s) checked"; exit 0; fi
echo "lint-review: $fails failure(s)"
exit 1
