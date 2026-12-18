# review-skills

The PR review skills for Claude Code, in one repo: **`review-prs`** (frontend, Angular/TypeScript), **`review-prs-be`** (backend, Python/FastAPI: Coach Builder and degreed-assistant) and **`review-prs-net`** (the .NET monolith `degreed/Degreed`: the main skill that routes to the team's `dg-pr-review` and `dg-maestro-review`).

Both do the same job in the same way: fetch the PR once, work out what the change does, run only the reviewers that change needs, verify every finding against the code, and post one review. The no-model steps (fetch, digest, citation check, CI failures, worktree) are shared; the language-specific parts (triage rules, agents, patterns) are per skill.

## Layout
```
common/scripts/    shared by both skills (edit here once)
  fetch-pr.sh        fetch the PR once: diff, stats, failing checks, changed files (--worktree copies them from the PR worktree)
  digest.sh          per-file diffs + a digest of the symbols the diff touches and who uses them
  verify-citations.sh  drop a finding whose cited line or token does not exist
  ci-failures.sh     why CI failed (Jest/Angular and pytest/ruff)
  dismissals.sh      remember findings a person dismissed (add/check/list/prune), so a re-review does not repeat them
  pr-followup.sh     CI states + unresolved review threads of a PR, comment text sanitised as untrusted (read-only)
  review-log.sh      append one metadata-only JSON line per review to ~/.claude/review-logs/reviews.jsonl (never PR text)
  pr-worktree.sh     a throwaway worktree of the PR head   cleanup-pr.sh   remove the fetch dir
fe/                review-prs: SKILL.md, agents/ (fe-*), references/, scripts/ (triage, split, scan, lint, check-report, find-endpoint), evals/
net/               review-prs-net: SKILL.md (routes to the team skills that live in degreed/Degreed) and scripts/triage.sh (the routing); no agents of its own
followup/          review-followup: SKILL.md, read-only; runs pr-followup.sh and reports what still blocks a reviewed PR
be/                review-prs-be: SKILL.md, agents/ (py-*), references/ (incl. the degreed-assistant repo profile), scripts/triage.sh
scripts/lint-skills.sh  CI lint: SKILL.md/agent frontmatter, referenced agents and scripts exist, bash -n
.github/workflows/lint.yml  runs that lint, shellcheck, and the evals on every PR
install.sh         installs one or both skills
```

## Install
```
gh api repos/praveen-degreed/review-skills/contents/install.sh -q .content | base64 -d | bash -s -- all     # or: fe | be | net | followup
REVIEW_SKILLS_SRC=$PWD ./install.sh all                                                                   # from a clone
CLAUDE_HOME=/tmp/try ./install.sh all                                                                     # try it without touching ~/.claude
```
The installer **copies** the shared scripts into each skill's own folder (`~/.claude/skills/review-prs/scripts`, `.../review-prs-be/scripts`), because a skill must be a self-contained folder. The repo keeps one source; each install keeps one copy per skill. A skill's own script of the same name wins over a shared one. The previous install of a skill is kept once in `~/.claude/backup-review-skills/`. It installs from `main` on GitHub: a change takes effect only after it is merged and the installer is re-run.

## Changing the skills (contributing)
- A fix to a shared step goes in `common/scripts` once and reaches both skills on the next install.
- `common/scripts/risk-tier.sh <fetch dir> --stack fe|be|net` rates every PR high, medium or low from paths, diff lines, dependencies and size (no model; rules and sources in `research/risk-tagging-prs.md` of the workspace). The fe skill approves `low` and `medium`; be and net approve only `low`. A clean review above that is posted as a comment ending `Ready for human approval`, because the skills post from a person's login. Evals: `common/evals/run-risk-evals.sh`.
- **Dismissals:** `common/scripts/dismissals.sh` stores a fingerprint (repo + file + category + severity + normalized summary, no line number; summary read from a file or stdin, at least 20 chars) in `~/.claude/review-logs/dismissals.jsonl` for 30 days; fe/be drop matching Medium/Low findings; Critical/High are never suppressed, in any category, and say `Suppressed <n> previously dismissed finding(s)` in the footer. **Follow-up:** `review-followup` (`pr-followup.sh <owner/repo> <pr>`) lists red CI and unresolved threads, skips fork PRs, and treats comment text as untrusted data. Evals: `common/evals/run-dismissal-evals.sh`.
- Rules that differ by language stay in `fe/` or `be/`. `triage.sh` is per skill on purpose (different file types and risks).
- After changing scripts, run `fe/evals/run-script-evals.sh`. Dex (the Slack reviewer bot) has its own permission check, `tests/check_permissions.py` in the Dex repo, to run after a script is added or renamed.
- Before a PR, run `scripts/lint-skills.sh`, `shellcheck -S warning` on the scripts, and the four evals (`fe/evals/run-script-evals.sh`, `common/evals/run-risk-evals.sh`, `common/evals/run-log-evals.sh`); CI runs the same.
- Every posted review carries `Coverage: all <n> selected reviewers ran` or `Missing coverage: <agents> (skipped or failed)`; with a reviewer missing the review is incomplete: comment-only, never an approve. `fe/scripts/lint-review.sh` (R15) enforces it for fe only; for be and net it is an instruction in SKILL.md, not checked by a script. The last step of each skill logs the run with `review-log.sh` (`REVIEW_LOG_DIR` overrides the folder).
- Agents must never post to GitHub; only the orchestrating skill does, with `gh pr review --body-file`.

## History
Replaces `fe-claude-skills/review-prs` and `be-claude-skills/review-prs`. `dev-guard` (the development-time coding standards skill) stays in `fe-claude-skills`.
