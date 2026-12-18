#!/usr/bin/env bash
# Self-check for common/scripts/review-log.sh: valid JSON (with and without jq), quotes survive, dir is 700, always exit 0.
set -u
here=$(cd "$(dirname "$0")" && pwd)
log="$here/../scripts/review-log.sh"
fail=0
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
ok() { local n=$1; shift; if "$@" >/dev/null; then echo "PASS $n"; else echo "FAIL $n"; fail=1; fi; }

run() { REVIEW_LOG_DIR="$work/logs" "$log" --repo 'o/r"x' --pr 7 --stack be --tier low --verdict approve --findings 2 --agents-run 'a,b"c' --agents-skipped d --duration-s 9; }
ok "exit 0" run
perm() { [ "$(stat -c %a "$1" 2>/dev/null || stat -f %Lp "$1")" = 700 ]; }
ok "dir mode 700" perm "$work/logs"
# the same line again, built without jq (PATH holds no jq)
nojq=$(mktemp -d); for t in date mkdir tr sed printf; do ln -s "$(command -v $t)" "$nojq/$t" 2>/dev/null; done
nojq_run() { PATH="$nojq" REVIEW_LOG_DIR="$work/logs" /bin/bash "$log" --repo 'o/r"x' --pr 7 --stack be --tier low --verdict approve --findings 2 --agents-run 'a,b"c' --agents-skipped d --duration-s 9; }
ok "no-jq exit 0" nojq_run
two() { [ "$(wc -l <"$1" | tr -d ' ')" = 2 ]; }
ok "two lines" two "$work/logs/reviews.jsonl"
if command -v jq >/dev/null; then
  ok "both lines are valid JSON, quotes intact" jq -e -s 'length==2 and all(.[]; .repo=="o/r\"x" and .pr==7 and .agents_run==["a","b\"c"] and .agents_skipped==["d"] and .duration_s==9)' "$work/logs/reviews.jsonl"
fi
ok "unwritable dir still exits 0" env REVIEW_LOG_DIR=/proc/nope/x "$log" --pr 1
ok "bad args still exit 0" "$log" --bogus
ctl() { PATH="$nojq" REVIEW_LOG_DIR="$work/ctl" /bin/bash "$log" --repo "$(printf 'a\tb\001c')" --pr x --findings "" --duration-s 1; jq -e '.pr==0 and .findings==0 and (.repo|test("^ab?c$|^abc$"))' "$work/ctl/reviews.jsonl"; }
ok "no-jq: control chars stripped, non-numeric becomes 0" ctl
pr0() { PATH="$nojq" REVIEW_LOG_DIR="$work/pr0" /bin/bash "$log" --pr 007 --findings 08 --duration-s 009; jq -e '.pr==7 and .findings==8 and .duration_s==9' "$work/pr0/reviews.jsonl"; }
ok "no-jq: leading zeros stay valid JSON" pr0
exit $fail
