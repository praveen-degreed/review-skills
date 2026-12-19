#!/usr/bin/env bash
# Risk tier of a PR: high | medium | low. No model, read-only. Decides who may approve, not how deep the review is.
# Usage: risk-tier.sh <fetch-dir> --stack fe|be|net      (fetch-dir from fetch-pr.sh: files.txt, pr.diff, meta.json)
#
# Prints:
#   RISK <high|medium|low>
#   WHY  <tier>: <rule> (<first matching path or line>)        one line per rule that fired, highest first
#   APPROVE <allowed|human>                                   allowed for low and medium
# The same lines are written to <fetch-dir>/risk.txt, where lint-review.sh and the posting step read them.
#
# The tier is the highest of: (a) path and diff rules for the stack, (b) dependency rules, (c) bumps.
# A path or dependency rule sets a floor; bumps only raise it; nothing lowers it. The reviewer may raise
# the tier with a reason from the code (never lower it).
# Rules and sources: research/risk-tagging-prs.md (Kamei et al. 2013, OWASP Top 10 and LLM Top 10 2025,
# SqlPackage and EF Core data-loss docs, semver.org, GitHub rulesets).
set -u
die() { echo "risk-tier: $*" >&2; exit 2; }

dir="" stack=""
while [ $# -gt 0 ]; do
  case $1 in
    --stack) stack=${2:-}; shift ;;
    *) dir=$1 ;;
  esac
  shift
done
[ -d "$dir" ] && [ -f "$dir/files.txt" ] && [ -f "$dir/pr.diff" ] || die "usage: risk-tier.sh <fetch-dir> --stack fe|be|net"
case $stack in fe | be | net) ;; *) die "--stack must be fe, be or net" ;; esac

files="$dir/files.txt"
DEPFILES='(^|/)(requirements[^/]*\.txt|pyproject\.toml|poetry\.lock|uv\.lock|package\.json|package-lock\.json|yarn\.lock|pnpm-lock\.yaml|packages\.config|Directory\.Packages\.props|[^/]*\.csproj)$'
depre=$(printf '%s' "$DEPFILES" | tr 'A-Z' 'a-z')
# Path and diff rules read code only; dependency files have their own rules in (b).
codefiles=$(mktemp); trap 'rm -f "$codefiles"' EXIT
grep -E -i -v "$DEPFILES" "$dir/files.txt" >"$codefiles" || true
lines_of() { # changed lines of the files whose lower-cased path matches $1 and is not a dependency file
  awk -v p="$1" -v d="$depre" '/^diff --git /{ f = $3; sub(/^a\//, "", f); f = tolower(f); keep = (f ~ p) && !(f ~ d) } keep' "$dir/pr.diff" |
    grep -E '^[+-]' | grep -E -v '^(\+\+\+|---) '
}
meta() { [ -f "$dir/meta.json" ] && jq -r "$1 // empty" "$dir/meta.json" 2>/dev/null; }

rank() { case $1 in high) echo 3 ;; medium) echo 2 ;; *) echo 1 ;; esac; }
tier=low
why=""
fire() { # fire <tier> <rule> <evidence>
  why="${why}$(rank "$1") $1: $2 ($3)"$'\n'
  [ "$(rank "$1")" -gt "$(rank "$tier")" ] && tier=$1
  return 0
}
path_rule() { # path_rule <tier> <rule> <ERE on paths>
  local hit; hit=$(grep -E -i -m1 "$3" "$codefiles" 2>/dev/null) || true
  [ -n "$hit" ] && fire "$1" "$2" "$hit"
  return 0
}
diff_rule() { # diff_rule <tier> <rule> <ERE on changed lines> [ERE on paths the lines must come from]
  local hit
  hit=$(lines_of "${4:-.}" | grep -E -i -m1 "$3") || true
  [ -n "$hit" ] && fire "$1" "$2" "$(printf '%s' "$hit" | cut -c1-90)"
}

# Kinds of files
is_test() { grep -E -i -q '(\.spec\.ts|\.test\.ts|\.stories\.ts)$|(^|/)tests?/|(^|/)test_[^/]*\.py$|_test\.py$|conftest\.py$|Tests?(/|\.)|CypressTests/|/e2e/' <<<"$1"; }
is_doc() { grep -E -i -q '\.(md|mdx|rst|txt|png|svg|jpg)$|(^|/)docs?/' <<<"$1"; }
prod=0 tests=0 docs=0
while IFS= read -r f; do
  [ -z "$f" ] && continue
  if is_test "$f"; then tests=$((tests + 1)); elif is_doc "$f"; then docs=$((docs + 1)); else prod=$((prod + 1)); fi
done <"$files"

# (a) Path and diff rules
GATE='(^|/)\.(github|claude)/|(^|/)devops/|(^|/)deploy/|(^|/)Dockerfile|(^|/)CODEOWNERS$|(^|/)trunk/Build/'
path_rule high "gate or deploy config (defines the merge gate or the reviewer itself)" "$GATE"

case $stack in
  be)
    path_rule high "guardrail, validation or PII masking (OWASP LLM02, LLM07)" '(^|/)(guardrails?|validation)/|mask|(^|/)security/'
    path_rule high "agent tool, gate or approval step (OWASP LLM06 excessive agency)" '(^|/)llm/tools/|(^|/)gates?/|approval|action_guard'
    path_rule high "auth, middleware or settings (OWASP A01, A02, A07)" '(^|/)(middleware|auth|internal_auth|identity|permissions?)(/|[^/]*\.py$)|(^|/)server\.py$|(^|/)settings\.py$|(^|/)config/'
    path_rule high "model or provider (OWASP LLM03)" '(^|/)providers?/'
    diff_rule high "secret, token or signature handling" 'jwt|verify_signature|api[_-]?key|secret|password|bearer'
    diff_rule high "system prompt safety or tool text (OWASP LLM01)" 'system_?prompt|SystemMessage|ignore (all|previous)|do not reveal|must not|never (call|use|reveal)' 'prompt|persona|guardrail'
    path_rule medium "prompt template (model behaviour for every user)" 'prompt|persona'
    path_rule medium "Redis state, lock, checkpoint or stream" 'redis|session|lock|checkpoint|stream|conversation_store|session_baggage'
    path_rule medium "voice (LiveKit, STT, TTS)" 'livekit|realtime|voice|agent_session|(^|/)(stt|tts)'
    path_rule medium "contract other repos read (models, enums, schemas)" '(^|/)(request_and_response|models|schemas?|protocol)/'
    ;;
  net)
    diff_rule high "destructive SQL (data loss; SqlPackage BlockOnPossibleDataLoss)" '^[+-].*\b(DROP[[:space:]]+(TABLE|COLUMN|CONSTRAINT|INDEX)|ALTER[[:space:]]+COLUMN|TRUNCATE|sp_rename)\b' '\.sql$'
    diff_rule high "destructive EF migration" 'DropColumn|DropTable|AlterColumn|RenameColumn|DropForeignKey|migrationBuilder\.Sql\(' '/migrations/'
    path_rule high "authorization or identity (OWASP A01, A07)" '(^|/)authorization/|degreed\.authorization|degreed\.identity|identityservice|jwksservice|(^|/)security/|accessmanagement'
    path_rule high "config or startup (OWASP A02)" '(^|/)web\.config$|appsettings[^/]*\.json$|(^|/)program\.cs$|(^|/)startup\.cs$|trunk/configuration/|trunk/certificates/|bannedsymbols\.txt$'
    path_rule high "LLM surface: MCP, agents, GenAI (OWASP LLM01, LLM06)" 'degreed\.mcp/|degreed\.agents/|degreed\.agentservice/|degreed\.genai/'
    diff_rule high "secret, token or signature handling" 'jwt|signingkey|clientsecret|password|bearer|ValidateIssuer|ValidateAudience'
    path_rule medium "schema or stored procedure" 'degreed\.sqldb/|/migrations/'
    path_rule medium "Maestro or aicoach (cross-repo contracts)" 'maestro|aicoach'
    path_rule medium "public API controller or DTO (FE, mobile and Python clients read it)" '(^|/)controllers/[^/]*/?.*controller\.cs$|(^|/)viewmodels/|degreed\.common\.standard/models/'
    ;;
  fe)
    diff_rule high "HTML trust or sanitising (Angular security, XSS)" '^[+-].*(bypassSecurityTrust|\[innerHTML\]|\.innerHTML|outerHTML|insertAdjacentHTML|document\.write|DomSanitizer)'
    path_rule high "auth, interceptor or guard (OWASP A01, A07)" 'interceptor|(^|/)guards?/|\.guard\.ts$|(^|/)[^/]*auth[^/]*/|xsrf|csp'
    diff_rule high "link or URL built from text (LLM output handling, LLM05)" '^\+.*(\[href\]|\[attr\.href\]|javascript:)' '\.(html|ts)$'
    diff_rule medium "opens a URL taken from data in a new window" '^\+.*(window|defaultView)\??\.open\(' '\.ts$'
    path_rule medium "workspace-wide input (every Nx project)" '(^|/)(nx\.json|tsconfig\.base\.json|workspace\.json)$'
    path_rule medium "shared library (many apps)" '(^|/)libs/shared/'
    path_rule medium "shared state: service, store or facade" '\.(service|store|facade|state)\.ts$'
    path_rule medium "contract: model, payload or schema sent to a backend or agent" '\.models?\.ts$|payload|schema|a2ui|\.graphql$'
    ;;
esac

# (b) Dependencies: by what changed, never by who opened the PR
if grep -E -i -q "$DEPFILES" "$files"; then
  deplines=$(awk -v p="$depre" '/^diff --git /{ f = $3; sub(/^a\//, "", f); keep = (tolower(f) ~ p) } keep' "$dir/pr.diff" | grep -E '^[+-]' | grep -E -v '^(\+\+\+|---) ')
  AUTH='pyjwt|(^|[^a-z])jwt|cryptography|authlib|msal|azure-identity|redis-entraid|identitymodel|microsoft\.identity|aspnetcore\.authentication|jsonwebtoken|oauth|passport|bcrypt'
  SDK='openai|langchain|langgraph|livekit|google-genai|anthropic|azure-ai|semantic-kernel'
  PARSER='pypdf|lxml|python-docx|openpyxl|markdown|marked|dompurify|sanitize-html|html5lib|beautifulsoup|xml'
  FRAMEWORK='@angular/|@nx/|"nx"|entityframework|aspnetcore|fastapi|pydantic|starlette'
  hit=$(printf '%s\n' "$deplines" | grep -E -i -m1 "$AUTH") && fire high "auth, crypto or token library (OWASP A04, A07)" "$(printf '%s' "$hit" | cut -c1-80)"
  hit=$(printf '%s\n' "$deplines" | grep -E -i -m1 "$SDK") && fire high "model or agent SDK (OWASP LLM03)" "$(printf '%s' "$hit" | cut -c1-80)"
  # semver-major or 0.y minor: compare the removed and added version of each name
  major=$(printf '%s\n' "$deplines" | awk '
    { line = $0; sign = substr(line, 1, 1); line = substr(line, 2)
      if (match(line, /^[[:space:]]*"?[@A-Za-z0-9_.\/-]+"?[[:space:]]*(==|>=|~=|:|=)[[:space:]]*"?[~^]?[0-9]+\.[0-9]+/)) {
        s = substr(line, RSTART, RLENGTH); name = s; sub(/[[:space:]]*"?[[:space:]]*(==|>=|~=|:|=).*/, "", name); gsub(/[" \t]/, "", name)
        v = s; sub(/.*[^0-9.]/, "", v); split(v, n, ".")
        if (sign == "-") { oldM[name] = n[1]; oldm[name] = n[2] } else { newM[name] = n[1]; newm[name] = n[2] } } }
    END { for (k in newM) if (k in oldM) {
            if (newM[k] != oldM[k]) { print k " " oldM[k] "->" newM[k] " (major)"; exit }
            if (newM[k] == 0 && newm[k] != oldm[k]) { print k " 0." oldm[k] "->0." newm[k] " (0.y minor)"; exit }
            if (newm[k] - oldm[k] >= 10) { big = k " " oldM[k] "." oldm[k] "->" newM[k] "." newm[k] " (large minor jump)" } }
          if (big != "") print "MED " big }')
  case $major in
    "") ;;
    "MED "*) fire medium "large jump within one major" "${major#MED }" ;;
    *) fire high "semver-major or 0.y.z minor bump (semver.org: incompatible changes)" "$major" ;;
  esac
  hit=$(printf '%s\n' "$deplines" | grep -E -i -m1 "$PARSER") && fire medium "parser of untrusted input (OWASP A05)" "$(printf '%s' "$hit" | cut -c1-80)"
  hit=$(printf '%s\n' "$deplines" | grep -E -i -m1 "$FRAMEWORK") && fire medium "framework version (wide blast radius)" "$(printf '%s' "$hit" | cut -c1-80)"
  # a bot PR a person pushed to is no longer only the bot's change
  author=$(meta '.author.login'); humans=$(meta '[.commits[]? | select(.messageHeadline | test("^Merge (branch|remote-tracking branch|pull request)") | not) | .authors[]?.login] | map(select(test("\\[bot\\]$|^dependabot|^renovate") | not)) | length')
  # shellcheck disable=SC2221,SC2222 # dependabot* is covered by *bot*; the extra patterns document intent
  case $author in *bot* | dependabot* | renovate*) [ "${humans:-0}" -gt 0 ] && fire high "bot dependency PR with a person's commit" "$author + $humans commit author(s)" ;; esac
  # dependency files changed only under a test or tooling folder stay low
  prod_deps=$(grep -E -i "$DEPFILES" "$files" | grep -E -i -v '(^|/)(tests?|AISeleniumTests|e2e|tools|scripts)/' | head -1)
  [ -n "$prod_deps" ] && fire medium "production dependency change" "$prod_deps"
fi

# (c) Bumps: raise one step, never lower
raise() { case $tier in low) tier=medium ;; medium) tier=high ;; esac; }
adds=$(meta .additions); nfiles=$(meta .changedFiles); [ -n "$nfiles" ] || nfiles=$(grep -c . "$files")
if [ "${adds:-0}" -gt 1000 ] || [ "$nfiles" -gt 20 ]; then
  why="${why}0 bump: large change, Kamei et al. 2013 (${adds:-?} added, $nfiles files)"$'\n'; raise
fi
title=$(meta .title)
if [ "$tier" = low ] && [ "$prod" -gt 0 ]; then
  if printf '%s' "$title" | grep -E -i -q '^(fix|bug|hotfix)|\bfix(es)?\b'; then
    why="${why}0 bump: bug fix in production code, Kamei et al. 2013 (title: $(printf '%s' "$title" | cut -c1-60))"$'\n'; tier=medium
  elif [ "$tests" -eq 0 ]; then
    why="${why}0 bump: production code with no test change (Google eng-practices)"$'\n'; tier=medium
  fi
fi

{
  echo "RISK $tier"
  if [ -n "$why" ]; then
    printf '%s' "$why" | sort -s -r -k1,1 | cut -d' ' -f2- | sed 's/^/WHY  /'
  else
    echo "WHY  low: no risky path, diff or dependency rule fired, and no bump applied"
  fi
  # fe: this skill may approve medium (owner decision 2026-12-14); be and net stay low only.
  if [ "$tier" = low ] || { [ "$stack" = fe ] && [ "$tier" = medium ]; }; then echo "APPROVE allowed"; else echo "APPROVE human"; fi
} | tee "$dir/risk.txt"
