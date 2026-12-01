#!/usr/bin/env bash
set -euo pipefail

# Helper for the create-pr-az skill (Azure DevOps Pull Requests).
#
# Usage:
#   create-pr-az.sh local
#       Local only: NO `az` call, NO network. Parses the `origin` remote,
#       detects the current branch and the default branch.
#   create-pr-az.sh remote <org-url> <project> <repo> <source> <target>
#       Talks to Azure DevOps. Run it ONLY after the user approved the PR text.
#       Checks az prerequisites, that the source branch is pushed, and that no
#       active PR already exists for source -> target.
#
# Output: key=value lines on stdout. Problems go to stderr with an exit code:
#   2  bad usage / not in a git repo
#   3  origin is not an Azure DevOps remote
#   4  cannot determine the current branch or the default branch
#   10 az not installed
#   11 azure-devops extension missing
#   12 not logged in to az
#   13 source branch not pushed to origin
#   14 an active PR already exists (its id is printed as existing_pr_id=)

die() { local code="$1"; shift; echo "$*" >&2; exit "$code"; }

url_decode() { printf '%b' "$(printf '%s' "$1" | sed 's/+/ /g; s/%\([0-9A-Fa-f][0-9A-Fa-f]\)/\\x\1/g')"; }

mode_local() {
    git rev-parse --is-inside-work-tree >/dev/null 2>&1 || die 2 "Not inside a git repository"

    local remote org project repo
    remote=$(git remote get-url origin 2>/dev/null) || die 3 "No 'origin' remote found"
    remote="${remote%/}"

    if [[ "$remote" =~ ssh\.dev\.azure\.com[:/]v3/([^/]+)/([^/]+)/([^/]+)$ ]]; then
        org="${BASH_REMATCH[1]}"; project="${BASH_REMATCH[2]}"; repo="${BASH_REMATCH[3]}"
    elif [[ "$remote" =~ ^https://([^@/]+@)?dev\.azure\.com/([^/]+)/([^/]+)/_git/([^/]+)$ ]]; then
        org="${BASH_REMATCH[2]}"; project="${BASH_REMATCH[3]}"; repo="${BASH_REMATCH[4]}"
    elif [[ "$remote" =~ ^https://([^./@]+)\.visualstudio\.com/(DefaultCollection/)?([^/]+)/_git/([^/]+)$ ]]; then
        org="${BASH_REMATCH[1]}"; project="${BASH_REMATCH[3]}"; repo="${BASH_REMATCH[4]}"
    else
        die 3 "origin is not an Azure DevOps remote: $remote"
    fi
    project=$(url_decode "$project")
    repo=$(url_decode "${repo%.git}")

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
    echo "org_url=https://dev.azure.com/$org"
    echo "project=$project"
    echo "repo=$repo"
    echo "source_branch=$source"
    echo "default_branch=$default"
    if [ -n "$(git status --porcelain)" ]; then
        echo "warning=Working tree has uncommitted changes that will NOT be part of the PR"
    fi
}

mode_remote() {
    [ "$#" -eq 5 ] || die 2 "Usage: create-pr-az.sh remote <org-url> <project> <repo> <source> <target>"
    local org_url="$1" project="$2" repo="$3" source="$4" target="$5"

    command -v az >/dev/null 2>&1 || die 10 "az CLI not found. Install it: https://learn.microsoft.com/cli/azure/install-azure-cli"
    az extension show --name azure-devops >/dev/null 2>&1 \
        || die 11 "azure-devops extension missing. Run: az extension add --name azure-devops"
    az account show >/dev/null 2>&1 || die 12 "Not logged in to az. Run: az login"

    git ls-remote --exit-code --heads origin "$source" >/dev/null 2>&1 \
        || die 13 "Branch '$source' is not pushed to origin. Run: git push -u origin $source"

    local existing
    existing=$(az repos pr list --organization "$org_url" --project "$project" --repository "$repo" \
        --source-branch "$source" --target-branch "$target" --status active \
        --query "[0].pullRequestId" -o tsv 2>/dev/null || true)
    if [ -n "$existing" ] && [ "$existing" != "None" ]; then
        echo "existing_pr_id=$existing"
        die 14 "An active PR already exists for $source -> $target: $org_url/$project/_git/$repo/pullrequest/$existing"
    fi

    echo "az=ok"
    echo "source_pushed=yes"
    echo "existing_pr_id="
}

case "${1:-}" in
    local)  mode_local ;;
    remote) shift; mode_remote "$@" ;;
    *)      die 2 "Usage: create-pr-az.sh local | remote <org-url> <project> <repo> <source> <target>" ;;
esac
