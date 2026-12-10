#!/usr/bin/env bash
# Checks that a review agent really read what it judged, from the closing lines of its report. No model, read-only.
# Usage: check-report.sh <fetch-dir> --agent <name> [--passes "<pass>, <pass>"] [--files <path>,<path>] < report.txt
#   report.txt: the agent's report, or at least its `Opened:`, `Standards read:` and `Reuse checked:` lines.
# Checks:
#   OPENED     every changed file in the agent's scope is on the `Opened:` line, read whole or in ranges.
#              A file of 400 lines or fewer: whole, or ranges covering every added line and 75% of the file.
#              A path with no ranges counts as read whole, unless its entry says diff or grep only.
#              A longer file: ranges covering every added line. Entries that only name a diff or a grep do not count.
#   STANDARDS  every repo standard that standards.txt lists for the agent's passes is on `Standards read:`
#              (an entry that says it was not opened does not count).
#   REUSE      agents that own reuse (code, simplifier, impact, combined) end with a `Reuse checked:` line.
# Scope by agent: fe-test-analyzer -> changed spec files; fe-impact-analyzer and fe-simplifier -> changed non-spec .ts;
#   the others -> changed non-spec .ts and .html. --files overrides the scope. Deleted files are skipped.
# Output: `check-report: PASS <agent>` (exit 0), or MISSING lines plus one `FOLLOW-UP:` message to send the agent (exit 2).
# `check-report.sh <fetch-dir> --required --passes "..."` prints the standards those passes must read (no stdin).
# Exit 1 on bad usage.
set -u
die() { echo "check-report: $*" >&2; exit 1; }

dir=${1:-}; shift || true
[ -n "$dir" ] && [ -f "$dir/files.txt" ] && [ -f "$dir/pr.diff" ] || die "usage: check-report.sh <fetch-dir> --agent <name> [--passes \"...\"] [--files a,b] < report.txt"
agent=""; passes=""; files=""; required=0
while [ $# -gt 0 ]; do
  case "$1" in
    --required) required=1; shift ;;
    --agent) agent=${2:-}; shift 2 ;;
    --passes) passes=${2:-}; shift 2 ;;
    --files) files=${2:-}; shift 2 ;;
    *) die "unknown option: $1" ;;
  esac
done
# --required: print the repo standards an agent with these passes must read (one path per line), and exit.
# The orchestrator puts this list in the brief, so the agent reads them first instead of working the list out.
std_for_passes() {
  [ -n "$passes" ] && [ -f "$dir/standards.txt" ] && ! grep -q '^NONE' "$dir/standards.txt" || return 0
  plist=$(printf '%s' "$passes" | tr 'A-Z' 'a-z' | tr -c 'a-z0-9\n' ' ')
  grep '^STD ' "$dir/standards.txt" | while IFS= read -r l; do
    sp=$(printf '%s' "$l" | sed -n 's/.*PASSES: \(.*\) - .*/\1/p' | tr 'A-Z' 'a-z' | tr -c 'a-z0-9\n' ' ')
    for w in $sp; do case " $plist " in *" $w "*) printf '%s\n' "$l" | awk '{ print $2 }'; break ;; esac; done
  done
}
if [ "$required" = 1 ]; then std_for_passes; exit 0; fi
[ -n "$agent" ] || die "--agent is required"

tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
cat >"$tmp/report"
[ -s "$tmp/report" ] || die "empty report on stdin"

# ---------------------------------------------------------------- scope
if [ -n "$files" ]; then
  printf '%s\n' "$files" | tr ',' '\n' | sed 's/^ *//; s/ *$//' | grep -v '^$' >"$tmp/scope"
else
  case "$agent" in
    fe-test-analyzer) grep -E '\.spec\.ts$' "$dir/files.txt" ;;
    fe-impact-analyzer|fe-simplifier) grep -E '\.ts$' "$dir/files.txt" | grep -vE '\.(spec|test|d)\.ts$' ;;
    *) grep -E '\.(ts|html)$' "$dir/files.txt" | grep -vE '\.(spec|test|d)\.ts$' ;;
  esac >"$tmp/scope"
fi

# added head line numbers per file: file <TAB> line. Imports, blank lines and comment-only lines need no read.
awk '/^diff --git / { f = $4; sub(/^b\//, "", f); inh = 0; next }
  /^@@/ { match($0, /\+[0-9]+/); n = substr($0, RSTART + 1, RLENGTH - 1) + 0; inh = 1; next }
  !inh || /^\\/ || /^-/ { next }
  /^\+/ { t = substr($0, 2); if (t !~ /^[ \t]*$/ && t !~ /^[ \t]*(import[ {]|\} from |\/\/|\*|\/\*|<!--)/ && t !~ /^[ \t]*[A-Za-z_]+,[ \t]*$/) printf "%s\t%d\n", f, n; n++; next }
  { n++ }' "$dir/pr.diff" >"$tmp/added"

# a block of the report: from the line holding <label> to the next closing label
block() {
  awk -v want="$1" '
    { line = $0 }
    line ~ /(Opened|Standards read|Reuse checked|Naming candidates)[*]*:/ {
      inb = (index(line, want ":") > 0 || index(line, want "**:") > 0)
      if (inb) { sub(".*" want "[*]*:", "", line) }
    }
    inb { print line }' "$tmp/report"
}
block "Opened" | tr ';' '\n' >"$tmp/opened"
block "Standards read" | tr ';,' '\n\n' >"$tmp/stds"

missing=0; follow_files=""; follow_stds=""
: >"$tmp/out"

# ---------------------------------------------------------------- OPENED
while IFS= read -r p; do
  [ -n "$p" ] || continue
  [ -f "$dir/head/$p" ] || continue   # deleted file, or head not fetched
  nlines=$(awk 'END { print NR }' "$dir/head/$p")
  base=${p##*/}
  verdict=$(awk -v b="$base" -v n="$nlines" -v p="$p" -v addf="$tmp/added" '
    BEGIN {
      while ((getline l < addf) > 0) { split(l, a, "\t"); if (a[1] == p) add[++na] = a[2] + 0 }
      whole = 0; nr = 0
    }
    {
      e = $0; i = index(e, b)
      if (i == 0) next
      listed = 1
      # the next file name on the same entry ends this file'"'"'s part
      rest = substr(e, i + length(b))
      if (match(rest, /[A-Za-z0-9_.-]+\.(ts|html)/)) rest = substr(rest, 1, RSTART - 1)
      low = tolower(rest)
      neg = (low ~ /(not|never|no) (read|opened|open)|diffs? only|via (the )?diffs?|grep[^0-9]*only|only (a )?grep|from (the )?diff/)
      if (low ~ /whole/ && low !~ /not[^.]*whole/) whole = 1
      s = rest
      while (match(s, /[0-9]+ *(-|–|to) *[0-9]+/)) {
        r = substr(s, RSTART, RLENGTH); s = substr(s, RSTART + RLENGTH)
        gsub(/ /, "", r); gsub(/–|to/, "-", r); split(r, q, "-")
        if (q[2] + 0 >= q[1] + 0) { lo[++nr] = q[1] + 0; hi[nr] = q[2] + 0 }
      }
      if (neg && !whole && nr == 0) negated = 1
    }
    END {
      if (whole) { print "OK whole"; exit }
      # A path listed with no ranges and no "diff/grep only" note is a whole read: the prompts ask for `Opened: <every head/<path> you read whole>`.
      if (nr == 0) { print (negated ? "NO diff or grep only" : listed ? "OK whole" : "NO not on the Opened line"); exit }
      miss = ""; cnt = 0
      for (k = 1; k <= na; k++) { ok = 0; for (j = 1; j <= nr; j++) if (add[k] >= lo[j] && add[k] <= hi[j]) ok = 1; if (!ok) { cnt++; if (cnt <= 4) miss = miss (miss ? "," : "") add[k] } }
      for (x = 1; x <= n; x++) for (j = 1; j <= nr; j++) if (x >= lo[j] && x <= hi[j]) { cov++; break }
      if (cnt) { print "NO ranges miss " cnt " added line(s): " miss (cnt > 4 ? ",..." : ""); exit }
      if (n <= 400 && cov * 100 < n * 75) { print "NO ranges cover " cov " of " n " lines (read it whole)"; exit }
      print "OK ranges"
    }' "$tmp/opened")
  case "$verdict" in
    OK*) ;;
    *) missing=1
       echo "MISSING-FILE $p ($nlines lines): ${verdict#NO }" >>"$tmp/out"
       if [ "$nlines" -gt 400 ]; then
         hunks=$(awk -F'\t' -v f="$p" '$1 == f { if (s == "") { s = $2; e = $2 } else if ($2 == e + 1) e = $2; else { o = o (o ? ", " : "") s "-" e; s = $2; e = $2 } } END { if (s != "") o = o (o ? ", " : "") s "-" e; print o }' "$tmp/added")
         follow_files="$follow_files; head/$p in ranges covering the added lines ${hunks:-?} plus 40 lines around them"
       else
         follow_files="$follow_files; head/$p whole"
       fi ;;
  esac
done <"$tmp/scope"

# ---------------------------------------------------------------- STANDARDS
if [ -n "$passes" ] && [ -f "$dir/standards.txt" ] && ! grep -q '^NONE' "$dir/standards.txt"; then
  std_for_passes | while IFS= read -r f; do
    b=${f##*/}
    ok=$(awk -v b="$b" 'index($0, b) { low = tolower($0); if (low !~ /(did not|didn.t|not) (open|read)|skipped|not opened|summary only|from (the )?standards\.txt/) ok = 1 } END { print ok + 0 }' "$tmp/stds")
    [ "$ok" = 1 ] || echo "$f"
  done >"$tmp/stdmiss"
  if [ -s "$tmp/stdmiss" ]; then
    missing=1
    while IFS= read -r f; do echo "MISSING-STD $f (standards.txt lists it for your passes)" >>"$tmp/out"; done <"$tmp/stdmiss"
    follow_stds=$(paste -sd ',' "$tmp/stdmiss" | sed 's/,/, /g')
  fi
  grep -q 'Standards read' "$tmp/report" || echo "MISSING-LINE Standards read: (the report has no such line)" >>"$tmp/out"
fi

# ---------------------------------------------------------------- REUSE
case "$agent" in
  fe-code-reviewer|fe-simplifier|fe-impact-analyzer|fe-combined-reviewer)
    if ! grep -q 'Reuse checked' "$tmp/report"; then
      missing=1; echo "MISSING-LINE Reuse checked: (required for $agent)" >>"$tmp/out"
    fi ;;
esac

if [ "$missing" = 0 ]; then
  echo "check-report: PASS $agent"
  exit 0
fi
cat "$tmp/out"
msg="Follow-up (one only): your report is not accepted yet."
[ -n "$follow_files" ] && msg="$msg Read with the Read tool${follow_files#;}."
[ -n "$follow_stds" ] && msg="$msg Read in the Checkout and cite by line: $follow_stds."
grep -q '^MISSING-LINE Reuse' "$tmp/out" && msg="$msg End with a Reuse checked: line."
msg="$msg Then re-check your findings against what you read and re-report them with exact head line numbers, plus updated Opened: and Standards read: lines."
echo "FOLLOW-UP: $msg"
exit 2
