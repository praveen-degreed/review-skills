#!/usr/bin/env bash
# Deterministic leads for a human-style review of the ADDED lines of a PR. No model, no gh, read-only.
# Usage: review-scan.sh <fetch-dir> [<checkout-dir>]     (writes <fetch-dir>/scan.txt and prints it)
#
# Every line is a LEAD, not a finding: the reviewer opens the cited line and the existing code it points at,
# and reports only what holds up. Line numbers are head/<path> line numbers (same as verify-citations.sh).
# Sections:
#   NEARBY     utils/constants/helpers files next to each changed file, and whether the file imports them
#   REUSE      a new symbol that is already defined elsewhere in the repo; a hand-rolled version of a shared util
#              that still exists (checked in libs/shared/core/utils before it is named)
#   CONSTANT   magic numbers, repeated string literals, inline regexes, URL literals, and where a constants file lives
#   GROW       files over 300 lines the PR grows by 20+ lines, with what the file does and what the added lines do
#   SERVICE    service mixing HTTP, state and UI; a service that subscribes itself or takes a component instance
#   HELPER     methods over 50 lines or nested deeper than 3 levels where the PR adds a real share (10+ lines or a quarter)
#   PLACEMENT  exported types or sizeable pure functions inside component/service files; util/model/constants files that import from a component/service file
#   SECURITY   greps for XSS, secrets, insecure URLs, unsafe window/storage use in added lines
#   NAME       declared names that break passes.md Naming (generic words, single letters, booleans that are not a question (incl. computed() and @let),
#              type words in names, handlers named for the trigger, generic test fixtures)
#   COMMENT    comments that narrate the work (any count), and files adding 3+ comment lines
#   ENTRY      a second entry point: an added method named like an existing one or wrapping it (PARALLEL), and
#              caller-chosen mode flags: added boolean parameters and literal true/false arguments (FLAGARG)
# Without <checkout-dir> the REUSE symbol search and NEARBY are skipped (stated in the output).
set -u
die() { echo "review-scan: $*" >&2; exit 1; }

dir=${1:-}; co=${2:-}
[ -n "$dir" ] && [ -f "$dir/pr.diff" ] && [ -f "$dir/files.txt" ] || die "usage: review-scan.sh <fetch-dir> [<checkout-dir>]"
[ -n "$co" ] && [ ! -d "$co" ] && die "checkout dir not found: $co"

added="$dir/added.tsv"
# file <TAB> head line number <TAB> text, for every added line
awk '/^diff --git / { f = $4; sub(/^b\//, "", f); inh = 0; next }
  /^@@/ { match($0, /\+[0-9]+/); n = substr($0, RSTART + 1, RLENGTH - 1) + 0; inh = 1; next }
  !inh { next }
  /^\\/ { next }
  /^\+/ { printf "%s\t%d\t%s\n", f, n, substr($0, 2); n++; next }
  /^-/ { next }
  { n++ }' "$dir/pr.diff" >"$added"

ts_added="$dir/added-ts.tsv"
awk -F'\t' '$1 ~ /\.ts$/ && $1 !~ /\.(spec|test|d)\.ts$/' "$added" >"$ts_added"
web_added="$dir/added-web.tsv"
awk -F'\t' '($1 ~ /\.(ts|html)$/) && $1 !~ /\.(spec|test|d)\.ts$/' "$added" >"$web_added"
files_ts=$(cut -f1 "$ts_added" | sort -u)

out="$dir/scan.txt"
: >"$out"
emit() { printf '%s\n' "$*" >>"$out"; }
section() { emit ""; emit "== $1"; }
cap() { awk -v n="${1:-40}" 'NR <= n { print } NR == n + 1 { print "... (more omitted)" }'; }

gitco=0
[ -n "$co" ] && git -C "$co" rev-parse --git-dir >/dev/null 2>&1 && gitco=1
# defs <name> : where a symbol is defined in the repo (specs and typings excluded)
defs() {
  [ -n "$co" ] || return 0
  local re="(function|const|let|class|interface|type|enum)[[:space:]]+$1([^A-Za-z0-9_]|\$)"
  if [ "$gitco" = 1 ]; then
    git -C "$co" grep -n -E "$re" -- '*.ts' ':!*.spec.ts' ':!*.d.ts' 2>/dev/null | cut -c1-150 | head -4
  else
    (cd "$co" && grep -rEn --include='*.ts' --exclude='*.spec.ts' --exclude='*.d.ts' --exclude-dir=node_modules --exclude-dir=.git "$re" . 2>/dev/null | sed 's#^\./##' | cut -c1-150 | head -4)
  fi
}

emit "review-scan: leads for the added lines (not findings; open each cited line and the existing code before reporting)"

# ---------------------------------------------------------------- NEARBY
section "NEARBY (existing utils, constants and helpers next to the changed files)"
printf '%s\n' "$files_ts" | while IFS= read -r p; do
  [ -z "$p" ] && continue
  case $p in *.utils.ts | *.util.ts | *.helpers.ts | *.constants.ts | *.model.ts | *.models.ts | */constants.ts | */utils.ts) continue ;; esac
  d=$(dirname "$p")
  for base in "$d" "$(dirname "$d")"; do
    for root in "$dir/head" "$co"; do
      [ -n "$root" ] && [ -d "$root/$base" ] || continue
      # shellcheck disable=SC2010 # names are plain source files
      for n in $(cd "$root/$base" && ls 2>/dev/null | grep -E '(\.utils?|\.helpers?|\.constants?)\.ts$|^(constants|utils|helpers)\.ts$'); do
        full="$base/$n"
        [ "$full" = "$p" ] && continue
        stem=${n%.ts}
        if [ -f "$dir/head/$p" ] && grep -qE "from '[^']*/$stem'|from '\./$stem'" "$dir/head/$p"; then use="imported by $p"; else use="NOT imported by $p"; fi
        names=$(grep -E '^export (async )?(const|function|class|enum|interface|type) ' "$root/$full" 2>/dev/null | sed -E 's/^export (async )?(const|function|class|enum|interface|type) +([A-Za-z0-9_$]+).*/\3/' | head -12 | tr '\n' ' ')
        printf '%s\n' "NEARBY $full ($use) exports: ${names:-none}"
      done
    done
  done
done | sort -u | cap 15 >>"$out"
grep -q '^NEARBY' "$out" || emit "(none found next to the changed files)"

# ---------------------------------------------------------------- REUSE
section "REUSE (already exists elsewhere: use it, do not reinvent)"
# shellcheck disable=SC2034 # kept for the report format
reuse_n=0
if [ -z "$co" ]; then
  emit "(no checkout: not scanned)"
else
  # new module-level symbols: functions, arrow consts, exported classes/types/enums
  syms=$(awk -F'\t' '
    { t = $3
      if (match(t, /^[ \t]*(export )?(default )?(async )?function[ \t*]+[A-Za-z_$][A-Za-z0-9_$]*/)) { s = substr(t, RSTART, RLENGTH); sub(/.*function[ \t*]+/, "", s); print $1 "\t" $2 "\t" s }
      else if (match(t, /^[ \t]*(export )?(const|let)[ \t]+[A-Za-z_$][A-Za-z0-9_$]*[ \t]*(:[^=]+)?=[ \t]*(async )?(\(|function|[A-Za-z_$][A-Za-z0-9_$]*[ \t]*=>)/)) { s = t; sub(/^[ \t]*(export )?(const|let)[ \t]+/, "", s); sub(/[^A-Za-z0-9_$].*/, "", s); print $1 "\t" $2 "\t" s }
      else if (match(t, /^[ \t]*export (abstract )?(class|interface|type|enum)[ \t]+[A-Za-z_$][A-Za-z0-9_$]*/)) { s = substr(t, RSTART, RLENGTH); sub(/.*(class|interface|type|enum)[ \t]+/, "", s); print $1 "\t" $2 "\t" s }
    }' "$ts_added" | awk -F'\t' 'length($3) >= 8 && !seen[$1 FS $3]++')
  total=$(printf '%s\n' "$syms" | grep -c . || true)
  # one batched search for all new symbols (git only); falls back to one search per symbol
  defs_cache=""
  if [ "$gitco" = 1 ] && [ -n "$syms" ]; then
    alt=$(printf '%s\n' "$syms" | cut -f3 | head -80 | sed 's/\$/\\$/g' | paste -sd'|' -)
    defs_cache="$dir/.defs.tsv"
    git -C "$co" grep -n -o -E "(function|const|let|class|interface|type|enum)[[:space:]]+($alt)([^A-Za-z0-9_]|\$)" -- '*.ts' ':!*.spec.ts' ':!*.d.ts' 2>/dev/null |
      awk -F: '{ m = $3; for (i = 4; i <= NF; i++) m = m ":" $i; sub(/^[a-z]+[ \t]+/, "", m); sub(/[^A-Za-z0-9_$].*$/, "", m); print m "\t" $1 ":" $2 }' >"$defs_cache"
  fi
  printf '%s\n' "$syms" | head -80 | while IFS=$'\t' read -r f l name; do
    [ -z "$name" ] && continue
    if [ -n "$defs_cache" ]; then hits=$(awk -F'\t' -v n="$name" '$1 == n { print $2 }' "$defs_cache" | awk -F: -v f="$f" '$1 != f && $1 !~ /(test-utils|\/mocks?\/|\.mock\.)/' | head -3)
    else hits=$(defs "$name" | awk -F: -v f="$f" '$1 != f && $1 !~ /(test-utils|\/mocks?\/|\.mock\.)/'); fi
    [ -n "$hits" ] && emit "REUSE? $f:$l new '$name' is also defined at: $(printf '%s' "$hits" | cut -d: -f1,2 | head -3 | tr '\n' ' ')"
  done
  [ -n "$defs_cache" ] && rm -f "$defs_cache"
  [ "$total" -gt 80 ] && emit "($((total - 80)) more new symbols not searched)"

  # hand-rolled versions of shared utils, named only when the util still exists in libs/shared/core/utils
  while IFS=$'\t' read -r re util why; do
    [ -z "$re" ] && continue
    found=$(RE="$re" awk -F'\t' '$3 ~ ENVIRON["RE"] { print $1 ":" $2 ": " substr($3, 1, 100) }' "$ts_added" | head -3)
    [ -z "$found" ] && continue
    where=""
    if [ "$gitco" = 1 ]; then
      where=$(git -C "$co" grep -n -E "export (const|function) $util([^A-Za-z0-9_]|\$)" -- 'libs/shared/core/utils' 2>/dev/null | head -1 | cut -d: -f1,2)
    fi
    [ -n "$where" ] || continue
    printf '%s\n' "$found" | while IFS= read -r hit; do emit "REUSE? ${hit%%: *} hand-rolled $why; shared util '$util' exists at $where (import from @degreed/core/utils)"; done
  done <<'EOF'
JSON\.parse\(JSON\.stringify	getDeepCopy	deep clone
(^|[^A-Za-z0-9_])encodeURIComponent\(	safeEncodeURIComponent	URL encoding
Math\.random\(\)\.toString\(36\)|crypto\.randomUUID\(	generateGuid	id generation
JSON\.stringify\(.*\) *===? *JSON\.stringify	deepEqual	deep comparison
\.startsWith\(['"]https?:	isUrlAbsolute	absolute URL check
EOF
  grep -q '^REUSE?' "$out" || emit "(no duplicate symbol or hand-rolled shared util found; the reviewer still searches for new helpers by behaviour)"
fi

# ---------------------------------------------------------------- CONSTANT
section "CONSTANT (move to a named constant; convention: <feature>.constants.ts next to the file)"
nonconst='^[ \t]*(import |export \{|export \* |//|\*|/\*)|(const|static readonly|readonly)[ \t]+[A-Z][A-Z0-9_]+[ \t]*[:=]'
NONCONST="$nonconst" awk -F'\t' '
  function clean(t) { gsub(/\x27[^\x27]*\x27|"[^"]*"|`[^`]*`/, "\"\"", t); sub(/\/\/.*/, "", t); return t }
  $3 ~ ENVIRON["NONCONST"] { next }
  { t = clean($3)
    if (match(t, /(^|[^A-Za-z0-9_.#$])[0-9][0-9]+([^A-Za-z0-9_.%]|$)/)) {
      v = substr(t, RSTART, RLENGTH); gsub(/[^0-9]/, "", v)
      if (v != "10" && v != "100" && v != "1000" && v + 0 > 1) { if (++cnt[$1] <= 5) print "CONSTANT? " $1 ":" $2 " magic number " v ": " substr($3, 1, 90); else more[$1] = cnt[$1] - 5 }
    }
  }
  END { for (f in more) print "CONSTANT? " f " +" more[f] " more magic numbers in this file" }' "$ts_added" | cap 30 >>"$out"
awk -F'\t' '
  function clean(t) { sub(/\/\/.*/, "", t); return t }
  /^[^\t]*\t[0-9]*\t[ \t]*(import |export \{)/ { next }
  { t = clean($3); if (t ~ /(^|[^A-Za-z0-9_])(import|from) /) next
    if (t ~ /\x27[ \t]*\|[ \t]|\|[ \t]*\x27/ || t ~ /^[ \t]*(export )?type[ \t]/) next
    while (match(t, /\x27[^\x27]+\x27/)) {
      s = substr(t, RSTART, RLENGTH); t = substr(t, RSTART + RLENGTH)
      if (length(s) < 6 || length(s) > 62 || s ~ /^\x27[.\/@]/ || s ~ / $/) continue
      k = $1 SUBSEP s; c[k]++; if (!(k in first)) first[k] = $2
    }
  }
  END { for (k in c) if (c[k] >= 2) { split(k, a, SUBSEP); print "CONSTANT? " a[1] ":" first[k] " string " a[2] " repeated " c[k] "x" } }' "$ts_added" | sort | cap 20 >>"$out"
awk -F'\t' '
  $3 ~ /\.(test|match|replace|split)\(\/[^\/]+\/[gimsuy]*[,)]|=[ \t]*\/[^\/* ][^\/]*\/[gimsuy]*;/ { print "CONSTANT? " $1 ":" $2 " inline regex: " substr($3, 1, 90) }
  $3 ~ /\x27https?:\/\/[^\x27]+\x27/ && $3 !~ /localhost|^[ \t]*(import|\/\/|\*)/ { print "CONSTANT? " $1 ":" $2 " URL literal: " substr($3, 1, 90) }' "$ts_added" | cap 15 >>"$out"
# where a constant would live
printf '%s\n' "$files_ts" | while IFS= read -r p; do
  [ -z "$p" ] && continue
  grep -q "^CONSTANT? $p:" "$out" || continue
  d=$(dirname "$p"); ex=""
  for base in "$d" "$d/constants" "$(dirname "$d")" "$(dirname "$d")/constants" "$(dirname "$(dirname "$d")")/constants"; do
    for root in "$dir/head" "$co"; do
      [ -n "$root" ] && [ -d "$root/$base" ] || continue
      # shellcheck disable=SC2010 # names are plain source files
      for n in $(cd "$root/$base" && ls 2>/dev/null | grep -E '\.constants?\.ts$|^constants\.ts$'); do ex="$ex $base/$n"; done
    done
  done
  ex=$(printf '%s\n' $ex | awk 'NF && !seen[$0]++' | head -4 | tr '\n' ' ')
  if [ -n "$ex" ]; then emit "CONSTANT-HOME $p: existing ${ex}(add there or follow its naming)"; else emit "CONSTANT-HOME $p: no constants file nearby (create <feature>.constants.ts named after the feature, next to it)"; fi
done
grep -q '^CONSTANT' "$out" || emit "(none)"

# ---------------------------------------------------------------- GROW
# A file over 300 lines that the PR grows by 20+ lines (or a new file over 300 lines): list what the file
# does and what the added lines do, so the reviewer can say where the added code belongs.
section "GROW (big files the PR makes bigger: move the added responsibility out; passes.md Responsibility)"
for p in $files_ts; do
  nadd=$(awk -F'\t' -v f="$p" '$1 == f { n++ } END { print n + 0 }' "$ts_added")
  if [ -f "$dir/head/$p" ]; then nlines=$(awk 'END { print NR }' "$dir/head/$p"); src="$dir/head/$p"
  else nlines=$nadd; src=""; fi   # head not fetched: the added lines are a lower bound (the whole file when it is new)
  [ "$nlines" -gt 300 ] && [ "$nadd" -ge 20 ] || continue
  case "$p" in *.model.ts|*.models.ts|*.types.ts|*.constants.ts|*.seed.ts|*mock*|*.events.ts|*.routes.ts|*.stories.ts|*fixture*) continue ;; esac   # data files: size is not a responsibility problem
  new=""; [ "$nadd" -ge "$nlines" ] && new="new file, "
  html="${p%.ts}.html"; tpl=""
  [ -f "$dir/head/$html" ] && tpl=", template $(awk 'END { print NR }' "$dir/head/$html") lines"
  jobs() { awk '
    function c(k, re) { if ($0 ~ re) n[k]++ }
    { c("deps", "inject\\("); c("http", "[Hh]ttp[A-Za-z]*\\.|rxResource|httpResource|resource\\(|fetch\\("); c("streams", "\\.subscribe\\(|\\.pipe\\(|Subject|WebSocket|EventSource|postMessage|addEventListener|\\.on\\("); c("timers", "setTimeout|setInterval|requestAnimationFrame"); c("dom", "nativeElement|document\\.|window\\.|ElementRef|Renderer2"); c("mapping", "\\.map\\(|\\.reduce\\(|\\.filter\\(|\\.sort\\(|JSON\\.parse"); c("state", "signal\\(|computed\\(|linkedSignal\\(|\\.set\\(|\\.update\\(") }
    END { o = ""; split("deps http streams timers dom mapping state", k, " "); for (i = 1; i <= 7; i++) if (n[k[i]]) o = o (o ? " " : "") k[i] "(" n[k[i]] ")"; print (o ? o : "none found") }'; }
  # shellcheck disable=SC2216,SC2217 # jobs is a function defined above
  if [ -n "$src" ]; then all=$(jobs <"$src"); else all=$(awk -F'\t' -v f="$p" '$1 == f { print $3 }' "$ts_added" | jobs); fi
  # shellcheck disable=SC2216 # jobs is a function defined above
  addjobs=$(awk -F'\t' -v f="$p" '$1 == f { print $3 }' "$ts_added" | jobs)
  # a real new job in the added lines, or a large addition, or a new big file; a few signals or bindings are wiring
  case "$addjobs" in *http*|*streams*|*timers*|*dom*|*mapping*) ;; *) [ "$nadd" -ge 60 ] || [ -n "$new" ] || continue ;; esac
  emit "GROW? $p:1 ${new}$nlines lines, $nadd added${tpl}; file does: $all; added lines do: $addjobs (rule: Medium; move the added responsibility to a utils mapper, a service/facade, a child component or a directive)"
done
grep -q '^GROW?' "$out" || emit "(none)"

# ---------------------------------------------------------------- SERVICE
# A service, facade or store is one kind: an API service (HTTP only), a state holder (signals, calls an API
# service) or a UI service (dialogs, toasts, navigation). Leads on ADDED lines that mix kinds, a service that
# subscribes itself, and a service that takes a component instance. passes.md Services.
section "SERVICE (service mixing HTTP, state and UI; self-subscribing service; component instance passed in: passes.md Services, Medium)"
export SVC_HTTP SVC_STATE SVC_UI
SVC_HTTP='inject\((NgxHttpClient|HttpClient)\)|httpResource[<(]'
SVC_STATE='(^|[^A-Za-z.])(signal|linkedSignal|computed)[<(]|BehaviorSubject|ReplaySubject|withState|createStore'
SVC_UI='inject\(([A-Za-z]*(Notifier|Toast|Dialog|Modal|Drawer|SnackBar)[A-Za-z]*|Overlay)\)|\.(navigate|navigateByUrl)\(|\.show(Error|Success|Info|Warning|Toast)\(|([Dd]ialog|[Mm]odal|[Dd]rawer)[A-Za-z]*\.open[A-Za-z]*\('
for p in $files_ts; do
  case "$p" in *.service.ts|*.facade.ts|*.store.ts|*-facade.ts|*-store.ts|*.state.ts) ;; *) continue ;; esac
  if [ -f "$dir/head/$p" ]; then src="$dir/head/$p"; else src=""; fi
  kinds() { awk 'BEGIN { h = ENVIRON["SVC_HTTP"]; s = ENVIRON["SVC_STATE"]; u = ENVIRON["SVC_UI"] } $0 ~ h { a = 1 } $0 ~ s { b = 1 } $0 ~ u { c = 1 } END { printf "%s%s%s", (a ? " http" : ""), (b ? " state" : ""), (c ? " ui" : "") }'; }
  if [ -n "$src" ]; then has=$(kinds <"$src"); else has=$(awk -F'\t' -v f="$p" '$1 == f { print $3 }' "$ts_added" | kinds); fi
  awk -F'\t' -v f="$p" -v has="$has" '
    BEGIN { h = ENVIRON["SVC_HTTP"]; s = ENVIRON["SVC_STATE"]; u = ENVIRON["SVC_UI"] }
    $1 != f || $3 ~ /^[ \t]*(\/\/|\*|\/\*)/ { next }
    function add(k, l, t) { if (!(k in first)) { first[k] = l; snip[k] = t } else more[k] = more[k] " :" l }
    { t = $3; sub(/^[ \t]+/, "", t); t = substr(t, 1, 60) }
    $3 ~ u && has ~ /http|state/ { add("ui", $2, t) }
    $3 ~ h && has ~ /state/ { add("http", $2, t) }
    $3 ~ /\.subscribe\(/ { add("sub", $2, t) }
    $3 ~ /[(,][ \t]*[A-Za-z_]+\??:[ \t]*([A-Z][A-Za-z]*Component|ComponentRef<[^>]*>)[ \t]*[,)]/ || $3 ~ /[(,][ \t]*(owner|host|caller|instance|component)\??:[ \t]*(object|unknown|any)[ \t]*[,)]/ { add("inst", $2, t) }
    END {
      k2 = has; sub(/ ui/, "", k2); m["ui"] = "UI side effect (toast, dialog or navigation) in a service that also does" k2 ": return the result; the component that ran the action toasts, opens the dialog or navigates (quality.md: one toast per user action, at the component)"
      m["http"] = "HTTP client in a state holder: put the call in a <feature>-api.service.ts that returns a cold Observable; the store calls it"
      m["sub"] = "service subscribes itself: return the cold Observable and let the caller subscribe (takeUntilDestroyed) or use rxResource at the consumer (angular.md Services); keep it only for a component-scoped store reacting to its own source, and say so"
      m["inst"] = "service takes a component instance or an owner object: pass data, signals or callbacks; a service must not know its caller"
      split("ui http sub inst", order, " ")
      for (i = 1; i <= 4; i++) { k = order[i]; if (k in first) printf "SERVICE? %s:%d %s: %s%s\n", f, first[k], m[k], snip[k], (k in more ? " (also" more[k] ")" : "") }
    }' "$ts_added"
done >>"$out"
grep -q '^SERVICE?' "$out" || emit "(none)"

# ---------------------------------------------------------------- HELPER
section "HELPER (long or deeply nested methods that contain added lines; split into small helpers)"
for p in $files_ts; do
  [ -f "$dir/head/$p" ] || continue
  tmp="$dir/.added-lines.tmp"
  awk -F'\t' -v f="$p" '$1 == f { print $2 }' "$ts_added" >"$tmp"
  nlines=$(awk 'END { print NR }' "$dir/head/$p")
  nadd=$(awk 'END { print NR }' "$tmp")
  awk -v f="$p" '
    function strip(t) { gsub(/\x27([^\x27\\]|\\.)*\x27|"([^"\\]|\\.)*"|`([^`\\]|\\.)*`/, "", t); sub(/\/\/.*/, "", t); return t }
    NR == FNR { add[$1] = 1; next }
    {
      t = strip($0); o = gsub(/\{/, "{", t); c = gsub(/\}/, "}", t)
      if (!inm) {
        if ($0 ~ /^[ \t]*(export )?(default )?(public |private |protected |static |async |readonly |get |set )*(async )?(function[ \t*]+)?[A-Za-z_$][A-Za-z0-9_$]*(<[^>]*>)?\(.*\)[^;=]*\{[ \t]*$/ || $0 ~ /^[ \t]*(public |private |protected |static |readonly )*[A-Za-z_$][A-Za-z0-9_$]*[ \t]*=[ \t]*(async )?\(.*\)[^;]*=>[ \t]*\{[ \t]*$/) {
          nm = $0; sub(/^[ \t]*(export )?(default )?(public |private |protected |static |async |readonly |get |set )*(async )?(function[ \t*]+)?/, "", nm); sub(/[^A-Za-z0-9_$].*/, "", nm)
          if (nm !~ /^(if|for|while|switch|catch|else|return|constructor|function|subscribe|pipe|map|tap|filter)$/ && nm != "") { inm = 1; start = FNR; depth = o - c; maxd = depth; addcnt = ((FNR in add) ? 1 : 0); if (depth <= 0) inm = 0 }
        }
      } else {
        depth += o - c; if (depth > maxd) maxd = depth; if (FNR in add) addcnt++
        if (depth <= 0) { inm = 0; len = FNR - start + 1; if (addcnt > 0 && (len > 50 || maxd >= 5) && (addcnt >= 10 || addcnt * 4 >= len)) printf "HELPER? %s:%d %s() is %d lines (%d added), max nesting %d (rule: <=50 lines, <=3 levels)\n", f, start, nm, len, addcnt, maxd - 1 }
      }
    }' "$tmp" "$dir/head/$p" >>"$out"
  rm -f "$tmp"
done
grep -q '^HELPER' "$out" || emit "(none)"

# ---------------------------------------------------------------- PLACEMENT
section "PLACEMENT (where code belongs: model, util or constants file; wrong import direction)"
role='\\.(component|service|store|directive|pipe|guard|resolver)\\.ts$'
# exported types declared inside a component/service file
awk -F'\t' -v role="$role" '
  $1 ~ role && $3 ~ /^export[ \t]+(abstract class|interface|type|enum)[ \t]/ && $3 !~ /^export[ \t]+abstract class[ \t]+[A-Za-z0-9_$]+(Component|Service|Store)/ {
    k = $3; sub(/^export[ \t]+/, "", k); sub(/[ \t].*/, "", k); n = $3; sub(/^export[ \t]+(abstract class|interface|type|enum)[ \t]+/, "", n); sub(/[^A-Za-z0-9_$].*/, "", n)
    r = $1; sub(/.*\./, "", r); sub(/\.ts$/, "", r); match($1, /\.(component|service|store|directive|pipe|guard|resolver)\.ts$/); r = substr($1, RSTART + 1, RLENGTH - 4)
    print "PLACE? " $1 ":" $2 " exported " k " " n " is declared in a " r " file: if it is a shared shape or part of the public API, move it to <feature>.model.ts"
  }' "$ts_added" | cap 15 >>"$out"
# wrong import direction: utils/helpers must not import a component file; models/constants/types must not import a component or service file
# (a util importing a service class to inject() it is fine, so utils are only checked against components)
awk -F'\t' '
  { u = ($1 ~ /\.(utils?|helpers?)\.ts$/); m = ($1 ~ /\.(constants?|models?|types)\.ts$/) }
  (u || m) && $3 ~ /^[ \t]*(import|export)[ \t].*from[ \t]+[\x27"][^\x27"]*\.(component|directive|service|store)[\x27"]/ {
    t = $3; sub(/.*from[ \t]+[\x27"]/, "", t); sub(/[\x27"].*/, "", t)
    if (u && t !~ /\.(component|directive)$/) next
    print "PLACE? " $1 ":" $2 " " (u ? "util" : "model/constants") " file imports from a " (t ~ /\.(component|directive)$/ ? "component" : "service") " file (" t "): wrong direction, move the shared symbol to a model/utils file both import"
  }' "$ts_added" | cap 15 >>"$out"
# sizeable pure module-level functions inside a component/service file
for p in $files_ts; do
  case $p in *.component.ts | *.service.ts | *.store.ts | *.directive.ts | *.pipe.ts | *.guard.ts | *.resolver.ts) ;; *) continue ;; esac
  [ -f "$dir/head/$p" ] || continue
  tmp="$dir/.added-lines.tmp"
  awk -F'\t' -v f="$p" '$1 == f { print $2 }' "$ts_added" >"$tmp"
  awk -v f="$p" '
    NR == FNR { add[$1] = 1; next }
    !inf && /^(export )?(async )?function[ \t*]+[A-Za-z_$]/ { inf = 1; start = FNR; nm = $0; sub(/^(export )?(async )?function[ \t*]+/, "", nm); sub(/[^A-Za-z0-9_$].*/, "", nm); impure = 0; addcnt = ((FNR in add) ? 1 : 0); next }
    !inf && /^(export )?const[ \t]+[A-Za-z_$][A-Za-z0-9_$]*[ \t]*(:[^=]+)?=[ \t]*(async )?\(.*\)[^;]*=>[ \t]*[{(]?[ \t]*$/ { inf = 1; start = FNR; nm = $0; sub(/^(export )?const[ \t]+/, "", nm); sub(/[^A-Za-z0-9_$].*/, "", nm); impure = 0; addcnt = ((FNR in add) ? 1 : 0); next }
    inf { if (/(inject\(|this\.|document\.|window\.)/) impure = 1; if (FNR in add) addcnt++
          if (/^(\}|\};|\);)[ \t]*$/) { inf = 0; len = FNR - start + 1; if (addcnt > 0 && !impure && len >= 12 && (addcnt >= 8 || addcnt * 4 >= len)) printf "PLACE? %s:%d module-level pure function %s() is %d lines in a component/service file: if reused or worth testing alone, move it to <feature>.utils.ts\n", f, start, nm, len } }
  ' "$tmp" "$dir/head/$p" >>"$out"
  rm -f "$tmp"
done
grep -q '^PLACE?' "$out" || emit "(none)"

# ---------------------------------------------------------------- CLASSBIND
# Several [class.x] bindings that repeat one condition, or many in one file, belong in one computed class string.
section "CLASSBIND (stacked [class.x] bindings: mandatory fix, one computed class string bound with [class])"
awk -F'\t' '
  $1 ~ /\.html$/ && $3 ~ /\[class\.[^]]+\]="/ {
    t = $3; sub(/^[^=]*="/, "", t); sub(/"[ \t]*$/, "", t); gsub(/[ \t]+/, " ", t)
    total[$1]++; if (!($1 in firstf)) firstf[$1] = $2
    if (t != "" && t !~ /^[ \t]*$/) { k = $1 SUBSEP t; cnt[k]++; if (!(k in first)) first[k] = $2 }
  }
  END {
    for (k in cnt) if (cnt[k] >= 3) { split(k, a, SUBSEP); printf "CLASSBIND? %s:%d %d [class.*] bindings share the condition `%s` (rule: Medium; collapse into one computed class string bound with [class])\n", a[1], first[k], cnt[k], substr(a[2], 1, 70) }
    for (f in total) if (total[f] >= 4) printf "CLASSBIND? %s:%d %d added [class.*] bindings in this file (rule: Medium; group the ones driven by the same signals into one computed class string)\n", f, firstf[f], total[f]
  }' "$web_added" | sort | cap 30 >>"$out"
grep -q '^CLASSBIND?' "$out" || emit "(none)"

# ---------------------------------------------------------------- COMMENT
# Added comment lines in non-spec code: most restate the code. Counts and long runs, so the review is not a guess.
section "COMMENT (work narration: mandatory fix at any count; other added comments: keep only a one-line non-obvious why, mandatory fix when 3 or more)"
awk -F'\t' '
  $1 ~ /\.(ts|html|scss)$/ && $1 !~ /\.(spec|test|d)\.ts$/ && $3 ~ /^[ \t]*(\/\/|\/\*\*|\*([ \t]|$)|<!--)/ && $3 !~ /(eslint|TODO|FIXME|@ts-|prettier-ignore)/ {
    n[$1]++; if (!($1 in firstf)) firstf[$1] = $2
    if ($1 == pf && $2 == pl + 1) run++; else run = 1
    if (run == 3) { rf[++nr] = $1; rl[nr] = $2 - 2 }
    pf = $1; pl = $2
    if (length($3) > 120) long[$1]++
  }
  END {
    for (f in n) if (n[f] >= 3) printf "COMMENT? %s:%d %d added comment lines%s (rule: Medium; delete the ones that restate the code, trim the rest to one line)\n", f, firstf[f], n[f], (long[f] ? sprintf(", %d over 120 chars", long[f]) : "")
    for (i = 1; i <= nr; i++) printf "COMMENT? %s:%d run of 3+ consecutive comment lines (rule: multi-line comment; reduce to one line or delete)\n", rf[i], rl[i]
  }' "$added" | sort | cap 40 >>"$out"
# comments about how the change was made (slices, the brief/plan/ticket, where code came from, other files' line numbers)
awk -F'\t' '
  $1 ~ /\.(ts|html|scss)$/ && $1 !~ /\.(spec|test|d)\.ts$/ && $3 ~ /^[ \t]*(\/\/|\/\*|\*([ \t]|$)|<!--)/ {
    t = tolower($3); why = ""
    if (t ~ /(^|[^a-z])(slice|phase) ?[0-9]+([^0-9]|$)/ || t ~ /(^|[^a-z])slices([^a-z]|$)/) why = "slices/phases of the work"
    else if (t ~ /(^|[^a-z])(the|this|per the|per) (brief|plan|spec|ticket|story)([^a-z]|$)/ || t ~ /(^|[^a-z])ac ?[0-9]+([^0-9]|$)/ || t ~ /acceptance criteri/) why = "the brief, plan, ticket or acceptance criteria"
    else if (t ~ /(^|[^a-z])ported( over)?( verbatim)?([^a-z]|$)/ || t ~ /(^|[^a-z])(moved|copied|lifted) (here |over )?from([^a-z]|$)/ || t ~ /legacy seam/ || t ~ /used to (live|be) (in|at)/) why = "where the code came from"
    else if ($3 ~ /[A-Za-z0-9_.-]+\.(ts|html|scss|cs|py):[0-9]+/) why = "line numbers in other files"
    else if (t ~ /(^|[^a-z])(pd|aidatasci|lxp)-[0-9]+/) why = "a ticket number"
    else if (t ~ /(as requested|note to (the )?reviewer|for the reviewer)/) why = "a note to the reviewer"
    if (why != "") { s = $3; sub(/^[ \t]+/, "", s); printf "COMMENT? %s:%d work narration (%s; rule: Medium at any count, delete it): %s\n", $1, $2, why, substr(s, 1, 80) }
  }' "$added" | cap 25 >>"$out"
grep -q '^COMMENT?' "$out" || emit "(none)"

# ---------------------------------------------------------------- DGAT
# quality.md: every interactive element in new or changed templates needs a data-dgat. Reads the whole tag at the PR head.
section "DGAT (interactive element added without data-dgat: quality.md, Medium)"
printf '%s\n' "$(cut -f1 "$web_added" | sort -u)" | while IFS= read -r p; do
  case "$p" in *.html|*.component.ts) ;; *) continue ;; esac
  [ -f "$dir/head/$p" ] || continue
  awk -F'\t' -v f="$p" '$1 == f { print $2 }' "$web_added" >"$dir/.addedlines.tmp"
  awk -v f="$p" '
    NR == FNR { add[$1] = 1; next }
    {
      line = $0
      if (!intag && match(line, /<(button|input|select|textarea|a)([ \t]|$)/)) { intag = 1; tag = ""; start = FNR; hot = 0 }
      if (intag) {
        tag = tag " " line
        if (line ~ />[ \t]*$/ || line ~ />[ \t]*[^<]*$/) {
          if (tag ~ /<input[^>]*type="hidden"/) { }
          else if (tag !~ /data-dgat/ && (tag ~ /<(button|select|textarea|input)/ || tag ~ /\(click\)|href=|routerLink/)) { if (start in add) printf "DGAT? %s:%d interactive element without data-dgat: %s\n", f, start, substr(tag, 1, 70) }
          intag = 0
        }
      }
    }' "$dir/.addedlines.tmp" "$dir/head/$p"
done | head -20 >>"$out"
rm -f "$dir/.addedlines.tmp"
grep -q '^DGAT?' "$out" || emit "(none)"

# ---------------------------------------------------------------- IME
# An Enter handler that ignores IME composition sends half-typed Japanese/Chinese/Korean text.
section "IME (Enter handler without an isComposing check: multilingual input bug)"
cut -f1 "$web_added" | sort -u | while IFS= read -r p; do
  [ -f "$dir/head/$p" ] || continue
  grep -q 'isComposing\|keyCode *=== *229' "$dir/head/$p" && continue
  awk -F'\t' -v f="$p" '$1 == f && ($3 ~ /keydown\.enter|keyup\.enter|key *=== *.Enter./) { print "IME? " $1 ":" $2 " Enter handler, no event.isComposing check in this file: " substr($3, 1, 80) }' "$web_added" | head -2
done >>"$out"
grep -q '^IME?' "$out" || emit "(none)"

# ---------------------------------------------------------------- NAME
# Declared names that break passes.md Naming. Single-line declarations only; the reviewer still reads the rest.
section "NAME (names that break passes.md Naming: mandatory fix, one finding per file with old -> new)"
awk -F'\t' '
  function out(name, why) { if (seen[$1 SUBSEP name]++) return; if (++per[$1] > 8) { more[$1]++; return }
    printf "NAME? %s:%d `%s` %s\n", $1, (oline ? oline : $2), name, why }
  function declared(t,   m) {   # the name a declaration line declares, or ""
    if (match(t, /(^|[^A-Za-z0-9_$.])(const|let|var)[ \t]+[A-Za-z_$][A-Za-z0-9_$]*/)) { m = substr(t, RSTART, RLENGTH); sub(/.*(const|let|var)[ \t]+/, "", m); return m }
    if (match(t, /^[ \t]*((public|protected|private|readonly|static|override)[ \t]+)*[A-Za-z_$][A-Za-z0-9_$]*[ \t]*[?!]?[ \t]*(:[^=;(]+)?[ \t]=[ \t][^=>]/)) { m = t; sub(/^[ \t]*((public|protected|private|readonly|static|override)[ \t]+)*/, "", m); sub(/[^A-Za-z0-9_$].*/, "", m); return m }
    return ""
  }
  function boolexpr(e) {   # an expression that yields true/false: a comparison, a negation or a boolean call, not a ternary or ??
    sub(/^[ \t]*(\([^)]*\))?[ \t]*=>/, "", e)   # the computed() arrow itself
    if (e ~ /^[ \t]*\{/) return 0                  # a block body: the reviewer judges it
    sub(/=>.*/, "", e)                             # a comparison inside a nested callback (.find(x => x.id === id)) says nothing
    if (e ~ /[ \t]\?[ \t]/ || e ~ /\?\?/) return 0
    return (e ~ /^[ \t(]*!/ || e ~ /&&|\|\||===|!==|[ \t][<>]=?[ \t]|\.(some|every|has|includes|startsWith|endsWith)\(/)
  }
  function plain(n, t, where) {   # rules 1, 2 and 4 for one declared name
    if (n ~ /^(data|res|resp|response|result|value|val|obj|item|info|temp|tmp|flag|list|arr|stuff)$/) out(n, "generic word (rule 1: name what the value means)" where)
    else if (n ~ /^[A-Za-z]$/) out(n, "single letter (rule 2)" where)
    if (n ~ /[a-z0-9](Signal|Subject|BehaviorSubject|Observable|Array|Str|Obj)$/) out(n, "type word in the name (rule 4)" where)
  }
  function notquestion(n) { return n != "" && n !~ /^(is|has|can|should|was|were|did|will|are|does|needs)[A-Z0-9_]/ }
  # a computed() whose body starts on a later line: judge the next added lines of the same file
  pend != "" && $1 == pfile && $2 <= pline + 4 {
    body = body " " $3
    if (body ~ (pkind == "@let" ? ";" : "\\)[ \t]*;") || $2 == pline + 4) { if (boolexpr(body)) { oline = pline; out(pend, "boolean " pkind " that is not a yes/no question (rule 3: is/has/can/should…)"); oline = 0 } pend = "" }
  }
  pend != "" && ($1 != pfile || $2 > pline + 4) { pend = "" }
  # templates: @let and @for aliases (.html files and inline templates)
  $1 ~ /\.(html|ts)$/ && match($3, /@let[ \t]+[A-Za-z_$][A-Za-z0-9_$]*[ \t]*=/) {
    m = substr($3, RSTART, RLENGTH); sub(/@let[ \t]+/, "", m); sub(/[ \t]*=$/, "", m)
    e = substr($3, RSTART + RLENGTH); plain(m, $3, " (template @let)")
    if (notquestion(m) && e ~ /^[ \t]*$/) { pend = m; pkind = "@let"; pfile = $1; pline = $2; body = "" }
    else if (notquestion(m) && boolexpr(e)) out(m, "boolean @let that is not a yes/no question (rule 3: is/has/can/should…)")
  }
  $1 ~ /\.(html|ts)$/ && match($3, /@for[ \t]*\([ \t]*[A-Za-z_$][A-Za-z0-9_$]*[ \t]+of[ \t]/) {
    m = substr($3, RSTART, RLENGTH); sub(/@for[ \t]*\([ \t]*/, "", m); sub(/[ \t]+of[ \t]$/, "", m)
    plain(m, $3, " (template @for alias)")
  }
  $1 !~ /\.ts$/ || $1 ~ /\.d\.ts$/ { next }
  { t = $3; if (t ~ /^[ \t]*(\/\/|\/\*|\*)/) next
    spec = ($1 ~ /\.(spec|test)\.ts$/)
    n = declared(t)
    if (spec) {
      if (match(t, /class[ \t]+(Test[A-Za-z]*Comp[A-Za-z]*|Test(Host)?Component|Host[0-9]*|Comp[0-9]*|Dummy[A-Za-z0-9]*|Mock[0-9]*)([^A-Za-z0-9_]|$)/)) { c = substr(t, RSTART, RLENGTH); sub(/class[ \t]+/, "", c); sub(/[^A-Za-z0-9_]$/, "", c); out(c, "test host named for nothing (rule 6: name it for the scenario)") }
      if (n ~ /^(data|mockData|testData|obj|item|result|res|value|temp|tmp)$/) out(n, "generic fixture name (rule 6: name it for what it holds)")
      next
    }
    contract = (n ~ /^(value|checked)$/ && t ~ /=[ \t]*model[<(]/)   # Signal Forms contract names: rule exception
    if (contract) n = ""
    if (n ~ /^(data|res|resp|response|result|value|val|obj|item|info|temp|tmp|flag|list|arr|stuff)$/) out(n, "generic word (rule 1: name what the value means)")
    else if (n ~ /^[A-Za-z]$/ && t !~ /for[ \t]*\(/) out(n, "single letter outside a loop (rule 2)")
    if (notquestion(n) && match(t, /=[ \t]*computed(<boolean>)?\(/)) {
      if (t ~ /computed<boolean>/) out(n, "boolean computed() that is not a yes/no question (rule 3: is/has/can/should…)")
      else { rest = substr(t, RSTART + RLENGTH); if (rest ~ /=>[ \t]*\{/) { } else if (rest ~ /=>[ \t]*[^ \t]/) { if (boolexpr(rest)) out(n, "boolean computed() that is not a yes/no question (rule 3: is/has/can/should…)") } else { pend = n; pkind = "computed()"; pfile = $1; pline = $2; body = rest } }
    }
    if (n != "" && n !~ /^(is|has|can|should|was|were|did|will|are|does|needs)[A-Z0-9_]/ && \
        (t ~ /=[ \t]*signal(<boolean>)?\((true|false)\)/ || t ~ /:[ \t]*boolean[ \t]*(=|;)/ || t ~ /=[ \t]*(model|input)(<boolean>)?\((true|false)\)/ || t ~ /=[ \t]*(true|false)[ \t]*;[ \t]*$/)) {
      if (!(t ~ /(input|model)/ && n ~ /^(disabled|required|checked|readonly|hidden|open|selected|multiple|autofocus|expanded)$/)) out(n, "boolean that is not a yes/no question (rule 3: is/has/can/should…)")
    }
    if (n ~ /[a-z0-9](Signal|Subject|BehaviorSubject|Observable|Array|Str|Obj)$/) out(n, "type word in the name (rule 4)")
    if (match(t, /^[ \t]*((public|protected|private|static|async|override)[ \t]+)*(handleClick|handleChange|handleInput|handleSubmit|handleEvent|handle|onClick|onChange|onInput|onSubmit|onButtonClick|onEvent|process|doWork|execute|run|update)[ \t]*\([^)]*\)[ \t]*(:[^{]+)?\{[ \t]*$/)) {
      m = substr(t, RSTART, RLENGTH); sub(/^[ \t]*((public|protected|private|static|async|override)[ \t]+)*/, "", m); sub(/[ \t]*\(.*/, "", m)
      out(m, "names the trigger or a generic verb, not what it does (rule 5)")
    }
  }
  END { for (f in more) printf "NAME? %s: %d more names in this file\n", f, more[f] }' "$added" | cap 40 >>"$out"
grep -q '^NAME?' "$out" || emit "(none)"

# ---------------------------------------------------------------- ENTRY
# passes.md "One entry point": an added method whose camelCase words contain an existing method's words in order,
# with the same first and last word (stopAnyVoiceCall / stopVoiceCall), either in the same file or called from its
# body (a wrapper that only picks an argument); and mode flags the callers choose.
section "ENTRY (a second entry point or a caller-chosen flag: mandatory fix when it holds, passes.md One entry point)"
printf '%s\n' "$files_ts" | while IFS= read -r p; do
  [ -z "$p" ] && continue
  [ -f "$dir/head/$p" ] || continue
  adds=$(awk -F'\t' -v f="$p" '$1 == f { printf "%s ", $2 }' "$ts_added")
  [ -n "$adds" ] || continue
  awk -v p="$p" -v adds="$adds" '
    BEGIN { n = split(adds, a, " "); for (i = 1; i <= n; i++) isadd[a[i]] = 1 }
    function words(s, w,   k, i, c) { k = 0; for (i = 1; i <= length(s); i++) { c = substr(s, i, 1)
        if (c ~ /[A-Z]/ || k == 0) w[++k] = tolower(c); else w[k] = w[k] c }
      return k }
    function within(short, long,   sw, lw, ks, kl, i, j) {   # short words, in order, inside long; same first and last word
      if (short == long) return 0
      ks = words(short, sw); kl = words(long, lw)
      if (ks < 2 || ks >= kl || sw[1] != lw[1] || sw[ks] != lw[kl]) return 0
      j = 1; for (i = 1; i <= kl && j <= ks; i++) if (lw[i] == sw[j]) j++
      return j > ks }
    { line[NR] = $0 }
    $0 ~ /^[ \t]*((public|protected|private|static|async|override)[ \t]+)*[A-Za-z_$][A-Za-z0-9_$]*[ \t]*\([^)]*\)[ \t]*(:[^{=;]+)?\{[ \t]*$/ {
      m = $0; sub(/^[ \t]*((public|protected|private|static|async|override)[ \t]+)*/, "", m); sub(/[ \t]*\(.*/, "", m)
      if (m ~ /^(if|for|while|switch|catch|function|constructor|return)$/) next
      nm++; mname[nm] = m; mline[nm] = NR }
    END {
      for (i = 1; i <= nm; i++) {
        if (!isadd[mline[i]]) continue
        hit = 0
        for (j = 1; j <= nm; j++) if (j != i && (within(mname[j], mname[i]) || within(mname[i], mname[j]))) {
          printf "PARALLEL? %s:%d `%s` added next to `%s` (:%d) (rule: Medium, One entry point; make one method decide and delete the other)\n", p, mline[i], mname[i], mname[j], mline[j]; hit = 1; break }
        if (hit) continue
        last = (i < nm ? mline[i + 1] - 1 : NR); if (last > mline[i] + 30) last = mline[i] + 30
        for (l = mline[i] + 1; l <= last; l++) { t = line[l]
          while (match(t, /\.[A-Za-z_$][A-Za-z0-9_$]*\(/)) { c = substr(t, RSTART + 1, RLENGTH - 2); t = substr(t, RSTART + RLENGTH)
            if (within(c, mname[i])) { printf "PARALLEL? %s:%d `%s` wraps `%s` (called at :%d) (rule: Medium, One entry point; move the decision into %s and call it directly)\n", p, mline[i], mname[i], c, l, c; hit = 1; break } }
          if (hit) break }
      } }' "$dir/head/$p"
done | cap 12 >>"$out"
# boolean parameters on added declarations, and literal true/false arguments on added calls (one lead per method)
awk -F'\t' '
  $3 ~ /^[ \t]*(\/\/|\/\*|\*)/ { next }
  $3 ~ /^[ \t]*((public|protected|private|static|async|override)[ \t]+)*[A-Za-z_$][A-Za-z0-9_$]*[ \t]*\([^)]*([A-Za-z_$][A-Za-z0-9_$]*[ \t]*\??[ \t]*:[ \t]*boolean|[A-Za-z_$][A-Za-z0-9_$]*[ \t]*=[ \t]*(true|false))[^)]*\)/ && $3 !~ /(^|[^A-Za-z0-9_$])(if|for|while|switch|return|new|computed|signal|input|model|effect)[ \t]*\(/ {
    m = $3; sub(/^[ \t]*((public|protected|private|static|async|override)[ \t]+)*/, "", m); sub(/[ \t]*\(.*/, "", m)
    if (m !~ /^(constructor|set[A-Z].*|toggle[A-Za-z]*)$/) printf "FLAGARG? %s:%d `%s` takes a boolean parameter (rule: Medium, One entry point, when the method can read that fact itself; drop the parameter)\n", $1, $2, m
  }
  { t = $3
    while (match(t, /\.[A-Za-z_$][A-Za-z0-9_$]*\(([^()]*,[ \t]*)?(true|false)[ \t]*\)/)) {
      c = substr(t, RSTART + 1); sub(/\(.*/, "", c); t = substr(t, RSTART + RLENGTH)
      if (c ~ /^(set|next|emit|setValue|patchValue|update|toggle|of|resolve|reject|setItem|mockReturnValue|mockResolvedValue|enable|disable|focus|scrollIntoView|cloneNode|addEventListener|removeEventListener|setAttribute|toggleAttribute|markAsTouched|markAsDirty|toBe|toEqual|toHaveBeenCalledWith|subscribe|pipe|filter|map|startWith|apply|call|bind)$/) continue
      k = $1 SUBSEP c; if (!(k in first)) { first[k] = $2; order[++no] = k } else more[k] = more[k] " :" $2
    } }
  END { for (i = 1; i <= no; i++) { split(order[i], a, SUBSEP)
      printf "FLAGARG? %s:%d `%s(true|false)` literal flag at the call site%s (rule: Medium, One entry point, when %s can read that fact itself; callers make one plain call)\n", a[1], first[order[i]], a[2], (more[order[i]] ? " (also" more[order[i]] ")" : ""), a[2] } }' "$ts_added" | cap 12 >>"$out"
grep -qE '^(PARALLEL|FLAGARG)\?' "$out" || emit "(none)"

# ---------------------------------------------------------------- CAST
section "CAST (type holes: as never, as unknown as, as any; type the value or the fixture instead)"
awk -F'\t' '$1 ~ /\.ts$/ && $3 ~ /(as never|as unknown as|as any)([^A-Za-z0-9_]|$)/ { n[$1]++; if (!($1 in first)) first[$1] = $2 }
  END { for (f in n) if (n[f] >= 3) printf "CAST? %s:%d %d added casts (as never / as unknown as / as any) (rule: Medium in production code, Medium in specs per testing.md; a typed helper or fixture removes them)\n", f, first[f], n[f] }' "$added" | sort | cap 20 >>"$out"
grep -q '^CAST?' "$out" || emit "(none)"

# ---------------------------------------------------------------- ANGULAR
# Angular rules a checklist read misses. Each is a lead to confirm, not a finding.
section "ANGULAR (template method calls, effect() that moves focus, ngOnChanges beside signal inputs)"
# a method call WITH arguments in a binding, interpolation, @if/@for/@switch or @let re-runs on every change detection
awk -F'\t' '
  function hit(s) {
    return (s ~ /[{][{][^}]*[A-Za-z_][A-Za-z0-9_.]*[(][^()]+[)]/ ||
            s ~ /\[[A-Za-z0-9_.:-]+\]="[^"]*[A-Za-z_][A-Za-z0-9_.]*[(][^()]+[)]/ ||
            s ~ /@(if|for|switch) *[(].*[A-Za-z_][A-Za-z0-9_.]*[(][^()]+[)]/ ||
            s ~ /@let +[A-Za-z_]+ *=.*[A-Za-z_][A-Za-z0-9_.]*[(][^()]+[)]/)
  }
  $1 ~ /\.html$/ && $3 !~ /^[ \t]*<!--/ && $3 !~ /[$]any[(]/ && hit($3) {
    t = $3; sub(/^[ \t]+/, "", t)
    print "ANGULAR? " $1 ":" $2 " method call with arguments in a template (re-runs on every change detection; use computed(), @let or a pure pipe, angular.md): " substr(t, 1, 80)
  }' "$web_added" | head -12 >>"$out"
# focus moved from a plain effect() instead of afterRenderEffect()
awk -F'\t' '
  $3 ~ /(^|[^A-Za-z])effect\(/ && $3 !~ /[Aa]fterRender|afterNextRender/ { eff[$1] = $2 }
  $3 ~ /\.focus\(/ && ($1 in eff) && $2 - eff[$1] <= 15 && $2 >= eff[$1] {
    print "ANGULAR? " $1 ":" $2 " focus moved inside an effect(): use afterRenderEffect() (angular.md), a plain effect runs mid change detection"
  }' "$ts_added" | head -6 >>"$out"
# setTimeout used to wait for a render (focus, scroll, DOM read) instead of afterNextRender/afterRenderEffect
awk -F'\t' '
  $3 ~ /^[ \t]*(\/\/|\*)/ { next }
  $3 ~ /setTimeout\(/ { st[$1] = $2; txt[$1] = $3 }
  ($1 in st) && $2 - st[$1] <= 3 && $2 >= st[$1] && ($3 ~ /\.focus\(|scroll[A-Za-z]*\(|nativeElement|querySelector|getBoundingClientRect|detectChanges|markForCheck|[Ff]ocus[A-Za-z]*\(/ || (txt[$1] ~ /, *0 *\)/ && $1 ~ /\.(component|directive)\.ts$/)) && !(($1 SUBSEP st[$1]) in done) {
    done[$1, st[$1]] = 1
    print "ANGULAR? " $1 ":" st[$1] " setTimeout used to wait for rendering: use afterNextRender() or afterRenderEffect() (angular.md Post-render work: zoneless, a macrotask does not guarantee a render and is not cancelled on destroy)"
  }' "$ts_added" | head -6 >>"$out"
# ngOnChanges in a class that already uses signal inputs
awk -F'\t' '$3 ~ /ngOnChanges\(/ { print $1 "\t" $2 }' "$ts_added" | while IFS=$'\t' read -r p l; do
  [ -f "$dir/head/$p" ] && grep -qE 'input(\.required)?[(<]' "$dir/head/$p" && echo "ANGULAR? $p:$l ngOnChanges beside signal inputs: react with computed()/effect() on the signals instead (angular.md)"
done | head -4 >>"$out"
grep -q '^ANGULAR?' "$out" || emit "(none)"

# ---------------------------------------------------------------- SECURITY
section "SECURITY (verify each; most hits are fine in context)"
while IFS=$'\t' read -r re label; do
  [ -z "$re" ] && continue
  RE="$re" LABEL="$label" awk -F'\t' '$3 ~ ENVIRON["RE"] && $3 !~ /^[ \t]*(\/\/|\*)/ { print "SEC? " $1 ":" $2 " " ENVIRON["LABEL"] ": " substr($3, 1, 90) }' "$web_added" | head -5
done >>"$out" <<'EOF'
innerHTML|outerHTML	XSS sink
bypassSecurityTrust	sanitizer bypass
(^|[^A-Za-z0-9_.])eval\(|new Function\(|document\.write\(	code injection
(localStorage|sessionStorage)\.setItem\([^)]*([Tt]oken|[Pp]assword|[Ss]ecret|[Jj]wt|[Aa]uth)	secret in web storage
([Aa]pi[_-]?[Kk]ey|[Ss]ecret|[Pp]assw(or)?d|[Tt]oken|[Bb]earer)[A-Za-z_]*['"]? *[:=] *['"][A-Za-z0-9+/_=.-][A-Za-z0-9+/_=.-][A-Za-z0-9+/_=.-][A-Za-z0-9+/_=.-][A-Za-z0-9+/_=.-][A-Za-z0-9+/_=.-][A-Za-z0-9+/_=.-][A-Za-z0-9+/_=.-][A-Za-z0-9+/_=.-][A-Za-z0-9+/_=.-][A-Za-z0-9+/_=.-][A-Za-z0-9+/_=.-]+['"]	possible hardcoded secret
['"`]http://[^l]	insecure http URL
window\.open\(	window.open (validate URL, noopener)
(location\.(href|assign|replace)|window\.location) *(=|\()	redirect from data (validate target)
postMessage\(	postMessage (check target origin)
console\.(log|debug|info|warn|error|trace)\(|(^|[^A-Za-z0-9_.])debugger[;( ]	console output or debugger (security.md: remove before merge; PII/token leak risk)
Math\.random\(\)	Math.random is not secure for tokens or ids
EOF
awk -F'\t' '$1 ~ /\.html$/ && $3 ~ /target="_blank"/ && $3 !~ /rel=/ { print "SEC? " $1 ":" $2 " target=_blank without rel=noopener: " substr($3, 1, 90) }' "$web_added" | head -5 >>"$out"
awk -F'\t' '$1 ~ /\.html$/ && $3 ~ /\[(href|src|srcdoc)\]/ { print "SEC? " $1 ":" $2 " bound URL (sanitised by Angular; confirm the value is not user-controlled for a redirect): " substr($3, 1, 90) }' "$web_added" | head -5 >>"$out"
awk '/^SEC\?/ { f = 1 } END { exit !f }' "$out" || emit "(none)"

emit ""
emit "review-scan: $(grep -c -E '^(REUSE|CONSTANT|GROW|SERVICE|HELPER|PLACE|CLASSBIND|COMMENT|PARALLEL|FLAGARG|DGAT|IME|CAST|ANGULAR|SEC)\?' "$out") lead(s)"
rm -f "$added" "$ts_added" "$web_added"
cat "$out"
