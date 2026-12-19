#!/usr/bin/env bash
# Fetch a PR once into a temp dir so agents read local files instead of re-calling gh. Read-only.
# Usage: fetch-pr.sh <PR_NUMBER_OR_URL> [--repo owner/name] [--worktree DIR]   (first stdout line = temp dir)
#        fetch-pr.sh --local [BASE]                                            (run inside a git checkout)
# --worktree DIR: copy the changed files from the PR worktree (pinned to the PR head) instead of calling the GitHub API per file.
# --local [BASE]: no PR. Build the same fetch dir from the local checkout: the diff from the merge-base with BASE
#   (default origin/main) to the working tree, with staged, unstaged and untracked files. meta.json has "local": true.
#   No pr-ref.txt and no checks.txt are written, so the review says "Not verified: CI status".
set -u

die() { echo "fetch-pr: $*" >&2; exit 1; }

# Per-file +/- counts and the diff line of the first hunk, read from pr.diff.
write_stats() {
  awk 'function flush() { if (f != "") print f "\t+" a "\t-" d "\toffset " s }
    /^diff --git / { flush(); f = $4; sub(/^b\//, "", f); a = 0; d = 0; s = NR; inh = 0; next }
    /^@@/ { if (!inh) { s = NR; inh = 1 }; next }
    inh && /^\+/ { a++ } inh && /^-/ { d++ }
    END { flush() }' "$1/pr.diff" >"$1/stats.txt"
}

pr="" repo="" wt="" local=0 base=""
while [ $# -gt 0 ]; do
  case $1 in
    --repo) repo=${2:-}; shift ;;
    --worktree) wt=${2:-}; shift ;;
    --local) local=1; case ${2:-} in "" | --*) ;; *) base=$2; shift ;; esac ;;
    *) pr=$1 ;;
  esac
  shift
done

if [ "$local" = 1 ]; then
  [ -z "$pr" ] || die "--local takes no PR"
  command -v git >/dev/null || die "git not found"
  command -v jq >/dev/null || die "jq not found"
  top=$(git rev-parse --show-toplevel 2>/dev/null) || die "--local must run inside a git checkout"
  cd "$top" || die "cannot cd to $top"
  if [ -z "$base" ]; then
    git fetch origin main --quiet 2>/dev/null || echo "fetch-pr: cannot fetch origin/main, using the local copy" >&2
    base=origin/main
  fi
  git rev-parse --verify -q "$base^{commit}" >/dev/null || die "unknown base: $base"
  mb=$(git merge-base "$base" HEAD) || die "no merge-base between $base and HEAD"

  dir=$(mktemp -d "${TMPDIR:-/tmp/}review-pr-local.XXXXXX") || die "mktemp failed"
  echo "$dir"

  # Tracked changes: merge-base to the working tree (committed, staged and unstaged together).
  git diff --no-color --no-ext-diff "$mb" >"$dir/pr.diff" || die "git diff failed"
  git diff --name-only "$mb" >"$dir/files.txt" || die "git diff --name-only failed"
  # Untracked files show as new files (git diff --no-index exits 1 when the files differ).
  git ls-files --others --exclude-standard | while IFS= read -r f; do
    [ -f "$f" ] || continue
    git diff --no-color --no-ext-diff --no-index -- /dev/null "$f" >>"$dir/pr.diff"
    printf '%s\n' "$f" >>"$dir/files.txt"
  done
  [ -s "$dir/files.txt" ] || { rm -rf -- "${dir:?}"; die "no changes against $base"; }
  write_stats "$dir"

  branch=$(git rev-parse --abbrev-ref HEAD)
  jq -n --arg branch "$branch" --arg oid "$(git rev-parse HEAD)" --arg base "$base" --arg mb "$mb" \
    --argjson add "$(awk -F'\t' '{ s += substr($2, 2) } END { print s + 0 }' "$dir/stats.txt")" \
    --argjson del "$(awk -F'\t' '{ s += substr($3, 2) } END { print s + 0 }' "$dir/stats.txt")" \
    --argjson n "$(awk 'END { print NR }' "$dir/files.txt")" \
    '{ title: ("Local changes on " + $branch), body: "", additions: $add, deletions: $del, changedFiles: $n,
       headRefName: $branch, headRefOid: $oid, baseRefName: $base, mergeBase: $mb, local: true }' >"$dir/meta.json" || die "cannot write meta.json"
  wt=$top
else
  [ -n "$pr" ] || die "usage: fetch-pr.sh <PR_NUMBER_OR_URL> [--repo owner/name] [--worktree DIR] | fetch-pr.sh --local [BASE]"

  command -v gh >/dev/null || die "gh CLI not found; install it from https://cli.github.com"
  command -v jq >/dev/null || die "jq not found"
  gh auth status >/dev/null 2>&1 || die "gh is not authenticated; run 'gh auth login'"

  case $pr in
    http*://*/pull/*)
      repo=$(printf %s "$pr" | sed -E 's#^https?://[^/]+/([^/]+/[^/]+)/pull/.*#\1#')
      pr=$(printf %s "$pr" | sed -E 's#.*/pull/([0-9]+).*#\1#')
      ;;
  esac
  case $pr in *[!0-9]*) die "invalid PR: $pr" ;; esac
  [ -n "$repo" ] || repo=$(gh repo view --json nameWithOwner --jq .nameWithOwner 2>/dev/null) || die "cannot determine repo; pass --repo owner/name"

  dir=$(mktemp -d "${TMPDIR:-/tmp/}review-pr-$pr.XXXXXX") || die "mktemp failed"
  echo "$dir"

  printf '%s %s\n' "$repo" "$pr" >"$dir/pr-ref.txt"   # lets lint-review.sh warn when the PR head moved after this fetch
  gh pr view "$pr" --repo "$repo" --json title,body,additions,deletions,changedFiles,headRefName,headRefOid,baseRefName,author,commits >"$dir/meta.json" || die "cannot read PR $repo#$pr"
  gh pr diff "$pr" --repo "$repo" >"$dir/pr.diff" || die "cannot fetch diff"
  gh pr diff "$pr" --repo "$repo" --name-only >"$dir/files.txt" || die "cannot fetch file list"
  write_stats "$dir"
  gh pr checks "$pr" --repo "$repo" 2>/dev/null | awk -F'\t' '$2 == "fail"' >"$dir/checks.txt"

  # Reviews and inline comments other people already posted. Written NEXT TO the fetch dir, never inside it, so
  # that an agent reading the fetch dir cannot anchor on them. The orchestrator reads them only after its own
  # findings are verified, to cross-reference (see review-prs-net, Phase 3). Best effort: a failure here is not fatal.
  others="$dir.others"
  mkdir -p "$others" &&
    gh api --paginate "repos/$repo/pulls/$pr/reviews" >"$others/reviews.json" 2>/dev/null &&
    gh api --paginate "repos/$repo/pulls/$pr/comments" >"$others/comments.json" 2>/dev/null &&
    gh pr view "$pr" --repo "$repo" --json reviewDecision --jq '.reviewDecision' >"$others/decision.txt" 2>/dev/null ||
    echo "fetch-pr: could not save existing reviews; the cross-reference step will say so" >&2
fi

ref=$(jq -r .headRefName "$dir/meta.json")   # used only by the GitHub API path
: >"$dir/skipped.txt"
mkdir -p "$dir/head"
while IFS= read -r f; do
  [ -z "$f" ] && continue
  case $f in *.png | *.jpg | *.jpeg | *.gif | *.ico | *.woff | *.woff2 | *.ttf | *.lock) echo "$f (binary/lock)" >>"$dir/skipped.txt"; continue ;; esac
  if [ -n "$wt" ]; then
    [ -f "$wt/$f" ] && [ "$(wc -c <"$wt/$f")" -le 204800 ] || { echo "$f (deleted, unreadable or too large)" >>"$dir/skipped.txt"; continue; }
    mkdir -p "$dir/head/$(dirname "$f")" && cp "$wt/$f" "$dir/head/$f" || { echo "$f (copy failed)" >>"$dir/skipped.txt"; }
    continue
  fi
  json=$(gh api "repos/$repo/contents/$f?ref=$ref" 2>/dev/null) || { echo "$f (deleted or unreadable)" >>"$dir/skipped.txt"; continue; }
  size=$(printf %s "$json" | jq -r '.size // 0')
  if [ "$size" -gt 204800 ]; then echo "$f (${size} bytes, too large)" >>"$dir/skipped.txt"; continue; fi
  mkdir -p "$dir/head/$(dirname "$f")"
  printf %s "$json" | jq -r '.content | gsub("\n"; "") | @base64d' >"$dir/head/$f" || { rm -f "$dir/head/$f"; echo "$f (decode failed)" >>"$dir/skipped.txt"; }
done <"$dir/files.txt"
