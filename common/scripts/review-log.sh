#!/usr/bin/env bash
# Append ONE JSON line (metadata only: never a PR title, body, diff or comment) to
# ${REVIEW_LOG_DIR:-$HOME/.claude/review-logs}/reviews.jsonl. Observability never blocks a review: always exits 0.
# Usage: review-log.sh --repo O/R --pr N --stack fe|be|net --tier high|medium|low --verdict approve|request_changes|comment|skip
#                      --findings N --agents-run a,b --agents-skipped c,d --duration-s N
set -u

die() { echo "review-log: $*" >&2; exit 0; }

repo="" pr="" stack="" tier="" verdict="" findings=0 run="" skipped="" dur=0
while [ $# -gt 0 ]; do
  [ $# -ge 2 ] || die "usage: review-log.sh --repo --pr --stack --tier --verdict --findings --agents-run --agents-skipped --duration-s"
  case $1 in
    --repo) repo=$2 ;; --pr) pr=$2 ;; --stack) stack=$2 ;; --tier) tier=$2 ;; --verdict) verdict=$2 ;;
    --findings) findings=$2 ;; --agents-run) run=$2 ;; --agents-skipped) skipped=$2 ;; --duration-s) dur=$2 ;;
    *) die "unknown argument $1" ;;
  esac
  shift 2
done
num() { case $1 in "" | *[!0-9]*) echo 0 ;; *) echo $((10#$1)) ;; esac; }
findings=$(num "$findings"); dur=$(num "$dur"); pr=$(num "$pr")

dir=${REVIEW_LOG_DIR:-$HOME/.claude/review-logs}
( umask 077; mkdir -p "$dir" ) 2>/dev/null || die "cannot create $dir"
ts=$(date -u +%Y-%m-%dT%H:%M:%SZ)

if command -v jq >/dev/null 2>&1; then
  line=$(jq -cn --arg ts "$ts" --arg repo "$repo" --argjson pr "$pr" --arg stack "$stack" --arg tier "$tier" \
    --arg verdict "$verdict" --argjson findings "$findings" --arg run "$run" --arg skipped "$skipped" --argjson dur "$dur" \
    '{ts:$ts,repo:$repo,pr:$pr,stack:$stack,tier:$tier,verdict:$verdict,findings:$findings,
      agents_run:($run|split(",")|map(select(.!=""))),agents_skipped:($skipped|split(",")|map(select(.!=""))),duration_s:$dur}') || die "jq failed"
else
  # no jq: escape backslash, quote and control characters by hand
  esc() { printf '%s' "$1" | LC_ALL=C tr -d '\000-\037\177' | sed 's/\\/\\\\/g; s/"/\\"/g'; }
  arr() { local out="" a; local IFS=,; for a in $1; do [ -n "$a" ] && out="$out${out:+,}\"$(esc "$a")\""; done; printf '[%s]' "$out"; }
  line=$(printf '{"ts":"%s","repo":"%s","pr":%s,"stack":"%s","tier":"%s","verdict":"%s","findings":%s,"agents_run":%s,"agents_skipped":%s,"duration_s":%s}' \
    "$ts" "$(esc "$repo")" "$pr" "$(esc "$stack")" "$(esc "$tier")" "$(esc "$verdict")" "$findings" "$(arr "$run")" "$(arr "$skipped")" "$dur")
fi
printf '%s\n' "$line" >>"$dir/reviews.jsonl" 2>/dev/null || die "cannot write $dir/reviews.jsonl"
exit 0
