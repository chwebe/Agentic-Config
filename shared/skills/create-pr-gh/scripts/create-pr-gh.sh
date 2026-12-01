#!/usr/bin/env bash
set -euo pipefail

# Helper for the create-pr-gh skill (GitHub Pull Requests).
#
# Usage:
#   create-pr-gh.sh local
#       Local only: NO `gh` call, NO network. Parses the `origin` remote,
#       detects the current branch and the default branch.
#   create-pr-gh.sh remote <owner/repo> <source> <target>
#       Talks to GitHub. Run it ONLY after the user approved the PR text.
#       Checks gh prerequisites, that the source branch is pushed, and that no
#       open PR already exists for source -> target.
#
# Output: key=value lines on stdout. Problems go to stderr with an exit code:
#   2  bad usage / not in a git repo
#   3  origin is not a GitHub remote
#   4  cannot determine the current branch or the default branch
#   10 gh not installed
#   12 not logged in to gh
#   13 source branch not pushed to origin
#   14 an open PR already exists (its url is printed as existing_pr_url=)

die() { local code="$1"; shift; echo "$*" >&2; exit "$code"; }

mode_local() {
    git rev-parse --is-inside-work-tree >/dev/null 2>&1 || die 2 "Not inside a git repository"

    local remote slug
    remote=$(git remote get-url origin 2>/dev/null) || die 3 "No 'origin' remote found"
    remote="${remote%/}"

    if [[ "$remote" =~ ^(git@|ssh://git@)github\.com[:/]([^/]+/[^/]+)$ ]] \
        || [[ "$remote" =~ ^https://([^@/]+@)?github\.com/([^/]+/[^/]+)$ ]]; then
        slug="${BASH_REMATCH[2]%.git}"
    else
        die 3 "origin is not a GitHub remote: $remote"
    fi

    local source default
    source=$(git branch --show-current)
    [ -n "$source" ] || die 4 "Detached HEAD: check out a branch first"

    default=$(git symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null || true)
    default="${default#origin/}"
    if [ -z "$default" ]; then
        local c
        for c in main master; do
            if git rev-parse --verify --quiet "origin/$c" >/dev/null; then default="$c"; break; fi
        done
    fi
    [ -n "$default" ] || die 4 "Could not determine the default branch (no origin/HEAD, origin/main or origin/master)"

    echo "remote=$remote"
    echo "repo=$slug"
    echo "source_branch=$source"
    echo "default_branch=$default"
    if [ -n "$(git status --porcelain)" ]; then
        echo "warning=Working tree has uncommitted changes that will NOT be part of the PR"
    fi
}

mode_remote() {
    [ "$#" -eq 3 ] || die 2 "Usage: create-pr-gh.sh remote <owner/repo> <source> <target>"
    local slug="$1" source="$2" target="$3"

    command -v gh >/dev/null 2>&1 || die 10 "gh CLI not found. Install it: https://cli.github.com"
    gh auth status >/dev/null 2>&1 || die 12 "Not logged in to gh. Run: gh auth login"

    git ls-remote --exit-code --heads origin "$source" >/dev/null 2>&1 \
        || die 13 "Branch '$source' is not pushed to origin. Run: git push -u origin $source"

    local existing
    existing=$(gh pr list --repo "$slug" --head "$source" --base "$target" --state open \
        --json url --jq '.[0].url // empty' 2>/dev/null || true)
    if [ -n "$existing" ]; then
        echo "existing_pr_url=$existing"
        die 14 "An open PR already exists for $source -> $target: $existing"
    fi

    echo "gh=ok"
    echo "source_pushed=yes"
    echo "existing_pr_url="
}

case "${1:-}" in
    local)  mode_local ;;
    remote) shift; mode_remote "$@" ;;
    *)      die 2 "Usage: create-pr-gh.sh local | remote <owner/repo> <source> <target>" ;;
esac
