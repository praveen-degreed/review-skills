#!/usr/bin/env bash
# Remember findings a person dismissed (false positive / wont-fix) so a re-review does not post them again. No model, no network.
#
# Usage: dismissals.sh add <repo> <file> <category> <severity> [days]    summary on STDIN (never as an argument: it is PR text)
#        dismissals.sh check <repo> <file> <category> <severity>         summary on STDIN; exit 0 = suppressed, 1 = not
#        dismissals.sh list | prune
# Store: ${REVIEW_LOG_DIR:-$HOME/.claude/review-logs}/dismissals.jsonl (dir mode 700), one JSON object per line:
#   fp (sha256), file, category, severity, summary (<=80 chars), created, expires (epoch seconds). Nothing else from the PR is kept.
# fp = sha256(repo, file, category lowercased, severity lowercased, summary lowercased with whitespace collapsed). Digits stay
# significant; the line number is not part of it, so the dismissal survives line shifts. A summary under 20 chars is refused
# (too generic: it could hide unrelated findings). Critical/High are never stored or suppressed, and a dismissed Medium
# never matches a High. Default expiry 30 days; expired or corrupt lines are ignored, valid ones are never dropped by prune.
set -u
die() { echo "dismissals: $*" >&2; exit 2; }
command -v jq >/dev/null || die "jq required"
dir="${REVIEW_LOG_DIR:-$HOME/.claude/review-logs}"
store="$dir/dismissals.jsonl"

norm() { tr '[:upper:]' '[:lower:]' | tr '\r\n\t' '   ' | sed 's/  */ /g; s/^ //; s/ $//'; }
fp() { # <repo> <file> <category> <severity> <normalized summary>
  printf '%s\n%s\n%s\n%s\n%s' "$1" "$2" "$(printf '%s' "$3" | norm)" "$(printf '%s' "$4" | norm)" "$5" |
    { shasum -a 256 2>/dev/null || sha256sum; } | cut -d' ' -f1
}
live() { # live entries only; a corrupt line is skipped by itself (fromjson?), never hides the lines after it
  [ -f "$store" ] || return 0
  jq -R -c --argjson now "$(date +%s)" 'fromjson? | select(type == "object" and (.expires | type) == "number" and .expires > $now)' "$store"
}
summary() { # read stdin, normalize, refuse a generic one
  local t; t=$(cat | norm)
  [ "${#t}" -ge 20 ] || die "summary must be at least 20 characters (a generic one could hide other findings)"
  printf '%s' "$t"
}
sevok() { case $(printf '%s' "$1" | norm) in medium|low) ;; *) die "severity must be medium or low" ;; esac; }
nosuppress() { case $(printf '%s' "$1" | norm) in critical|high) return 0 ;; esac; return 1; }

cmd=${1:-}; [ $# -gt 0 ] && shift
case $cmd in
  add)
    [ $# -ge 4 ] && [ $# -le 5 ] || die "usage: dismissals.sh add <repo> <file> <category> <severity> [days]   (summary on stdin)"
    nosuppress "$4" && die "Critical/High findings are never dismissed"
    sevok "$4"
    days=${5:-30}; case $days in ''|*[!0-9]*) die "days must be a number" ;; esac
    t=$(summary) || exit 2
    umask 077; mkdir -p "$dir" && chmod 700 "$dir" || die "cannot create $dir"
    now=$(date +%s)
    jq -cn --arg fp "$(fp "$1" "$2" "$3" "$4" "$t")" --arg file "$2" --arg cat "$3" --arg sev "$4" --arg s "$(printf '%s' "$t" | cut -c1-80)" \
      --argjson c "$now" --argjson e "$((now + days * 86400))" \
      '{fp:$fp,file:$file,category:$cat,severity:$sev,summary:$s,created:$c,expires:$e}' >>"$store" || die "cannot write $store"
    echo "dismissed for $days days: $2 [$3/$4]" ;;
  check)
    [ $# -eq 4 ] || die "usage: dismissals.sh check <repo> <file> <category> <severity>   (summary on stdin)"
    nosuppress "$4" && exit 1
    sevok "$4"
    t=$(summary) || exit 2
    live | jq -e --arg fp "$(fp "$1" "$2" "$3" "$4" "$t")" 'select(.fp == $fp)' >/dev/null 2>&1 && exit 0
    exit 1 ;;
  list) live | jq -r '[.fp[0:8], (.expires | strftime("%Y-%m-%d")), .category, .severity, .file, .summary] | @tsv' ;;
  prune)
    [ -f "$store" ] || { echo "pruned 0"; exit 0; }
    before=$(wc -l <"$store"); tmp=$(mktemp "$dir/.prune.XXXXXX") || die "cannot write in $dir"
    live >"$tmp"; mv "$tmp" "$store"
    echo "pruned $((before - $(wc -l <"$store")))" ;;
  *) die "usage: dismissals.sh add|check|list|prune ..." ;;
esac
