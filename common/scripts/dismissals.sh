#!/usr/bin/env bash
# Remember findings a person dismissed (false positive / wont-fix) so a re-review does not post them again. No model, no network.
#
# Usage: dismissals.sh add <repo> <file> <category> <summary> [days]
#        dismissals.sh check <repo> <file> <category> <summary>     exit 0 = suppressed (live dismissal), 1 = not
#        dismissals.sh list | prune
# Store: ${REVIEW_LOG_DIR:-$HOME/.claude/review-logs}/dismissals.jsonl (dir mode 700), one JSON object per line:
#   fp (sha256), file, category, summary (<=80 chars), created, expires (epoch seconds). Nothing else from the PR is kept.
# fp = sha256(repo, file, category, normalized summary: lowercase, digit runs -> N, whitespace collapsed). The line
# number is not part of it, so the dismissal survives line shifts. Default expiry 30 days; expired entries are ignored and pruned.
set -u
die() { echo "dismissals: $*" >&2; exit 2; }
command -v jq >/dev/null || die "jq required"
dir="${REVIEW_LOG_DIR:-$HOME/.claude/review-logs}"
store="$dir/dismissals.jsonl"

fp() { # <repo> <file> <category> <summary>
  local norm
  norm=$(printf '%s' "$4" | tr '[:upper:]' '[:lower:]' | tr '\r\n\t' '   ' | sed 's/[0-9][0-9]*/N/g; s/  */ /g; s/^ //; s/ $//')
  printf '%s\n%s\n%s\n%s' "$1" "$2" "$3" "$norm" | { shasum -a 256 2>/dev/null || sha256sum; } | cut -d' ' -f1
}
live() { # print live entries only
  [ -f "$store" ] || return 0
  jq -c --argjson now "$(date +%s)" 'select(.expires > $now)' "$store" 2>/dev/null
}

cmd=${1:-}; [ $# -gt 0 ] && shift
case $cmd in
  add)
    [ $# -ge 4 ] && [ $# -le 5 ] || die "usage: dismissals.sh add <repo> <file> <category> <summary> [days]"
    days=${5:-30}; case $days in ''|*[!0-9]*) die "days must be a number" ;; esac
    umask 077; mkdir -p "$dir" && chmod 700 "$dir" || die "cannot create $dir"
    now=$(date +%s)
    summary=$(printf '%s' "$4" | tr '\r\n\t' '   ' | cut -c1-80)
    jq -cn --arg fp "$(fp "$1" "$2" "$3" "$4")" --arg file "$2" --arg cat "$3" --arg s "$summary" \
      --argjson c "$now" --argjson e "$((now + days * 86400))" \
      '{fp:$fp,file:$file,category:$cat,summary:$s,created:$c,expires:$e}' >>"$store" || die "cannot write $store"
    echo "dismissed for $days days: $2 [$3]" ;;
  check)
    [ $# -eq 4 ] || die "usage: dismissals.sh check <repo> <file> <category> <summary>"
    want=$(fp "$1" "$2" "$3" "$4")
    live | jq -e --arg fp "$want" 'select(.fp == $fp)' >/dev/null 2>&1 && exit 0
    exit 1 ;;
  list) live | jq -r '[.fp[0:8], (.expires | strftime("%Y-%m-%d")), .category, .file, .summary] | @tsv' ;;
  prune)
    [ -f "$store" ] || { echo "pruned 0"; exit 0; }
    before=$(wc -l <"$store"); tmp=$(mktemp "$dir/.prune.XXXXXX") || die "cannot write in $dir"
    live >"$tmp"; mv "$tmp" "$store"
    echo "pruned $((before - $(wc -l <"$store")))" ;;
  *) die "usage: dismissals.sh add|check|list|prune ..." ;;
esac
