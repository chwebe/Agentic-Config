#!/usr/bin/env bash
set -euo pipefail

# Collect the git context needed to write a PR description:
# commits, changed files and diff between the base branch and HEAD.
# Usage: pr-description.sh [base-branch]   (default: main, then master)

MAX_DIFF_LINES=1500

git rev-parse --is-inside-work-tree >/dev/null 2>&1 || { echo "Not inside a git repository" >&2; exit 1; }

resolve_base() {
    local candidate
    for candidate in "${1:-}" main master; do
        [ -z "$candidate" ] && continue
        if git rev-parse --verify --quiet "origin/$candidate" >/dev/null; then
            echo "origin/$candidate"; return 0
        elif git rev-parse --verify --quiet "$candidate" >/dev/null; then
            echo "$candidate"; return 0
        fi
    done
    return 1
}

BASE=$(resolve_base "${1:-}") || { echo "Could not find a base branch (tried: ${1:-}, main, master)" >&2; exit 1; }
CURRENT=$(git rev-parse --abbrev-ref HEAD)
MERGE_BASE=$(git merge-base "$BASE" HEAD)

if [ "$(git rev-parse HEAD)" = "$MERGE_BASE" ]; then
    echo "No commits on '$CURRENT' ahead of '$BASE' — nothing to describe" >&2
    exit 3
fi

echo "## Branch"
echo "$CURRENT -> $BASE"
echo
echo "## Commits"
git log --reverse --format='- %h %s%n%b' "$MERGE_BASE..HEAD" | sed '/^$/d'
echo
echo "## Files changed"
git diff --stat "$MERGE_BASE..HEAD"
echo
echo "## Diff"
git diff "$MERGE_BASE..HEAD" | head -n "$MAX_DIFF_LINES"
if [ "$(git diff "$MERGE_BASE..HEAD" | wc -l)" -gt "$MAX_DIFF_LINES" ]; then
    echo
    echo "[diff truncated at $MAX_DIFF_LINES lines — rely on the commits and file stats above]"
fi

if [ -n "$(git status --porcelain)" ]; then
    echo
    echo "## Warning"
    echo "Working tree has uncommitted changes that are NOT part of this description."
fi
