#!/usr/bin/env bash
# Lint the skills: frontmatter, referenced agents and scripts exist, bash -n on every .sh. No deps.
# Usage: scripts/lint-skills.sh [repo root]      (exit 1 on any problem)
set -u
die() { echo "lint-skills: $*" >&2; exit 2; }
root=${1:-$(cd "$(dirname "$0")/.." && pwd)}
[ -d "$root/common/scripts" ] || die "usage: lint-skills.sh [repo root]; '$root' is not the review-skills repo"
fails=0
bad() { echo "FAIL $1"; fails=$((fails + 1)); }

# the first --- ... --- block must hold name: and description:
frontmatter() {
  local fm; fm=$(awk 'NR == 1 && $0 != "---" { exit } NR > 1 && $0 == "---" { exit } NR > 1' "$1")
  [ -n "$fm" ] || { bad "$1: no frontmatter"; return; }
  printf '%s\n' "$fm" | grep -q '^name: *[^ ]' || bad "$1: frontmatter has no name"
  printf '%s\n' "$fm" | grep -q '^description:' || bad "$1: frontmatter has no description"
}

for stack in fe be net followup; do
  skill="$root/$stack/SKILL.md"
  [ -f "$skill" ] || { bad "$stack/SKILL.md missing"; continue; }
  frontmatter "$skill"
  for a in "$root/$stack"/agents/*.md; do [ -f "$a" ] && frontmatter "$a"; done
  # agents: names with the stack's agent prefix (fe-, py-); net has no agents of its own
  prefix=""; [ "$stack" = fe ] && prefix=fe; [ "$stack" = be ] && prefix=py
  if [ -n "$prefix" ]; then
    for n in $(grep -oE "\b$prefix-[a-z][a-z-]*[a-z]\b" "$skill" | sort -u); do
      [ -f "$root/$stack/agents/$n.md" ] || bad "$skill: agent $n is not in $stack/agents/"
    done
  fi
  # scripts: anything written as name.sh
  for s in $(grep -oE '[A-Za-z0-9_-]+\.sh\b' "$skill" | sort -u); do
    [ "$s" = install.sh ] && continue
    [ -f "$root/$stack/scripts/$s" ] || [ -f "$root/common/scripts/$s" ] || bad "$skill: script $s is in neither $stack/scripts/ nor common/scripts/"
  done
done

while IFS= read -r f; do
  bash -n "$f" 2>/dev/null || bad "$f: bash -n failed"
done < <(find "$root" -name '*.sh' -not -path '*/.git/*' -not -path '*/fixtures/*')

[ "$fails" -eq 0 ] && { echo "PASS lint-skills"; exit 0; }
echo "lint-skills: $fails problem(s)"; exit 1
