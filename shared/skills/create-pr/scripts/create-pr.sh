#!/usr/bin/env bash
set -euo pipefail

# Helper for the create-pr router skill.
# Reads the `origin` remote (local only, no network) and prints the platform.
#
# Output: platform=az | gh | unknown   (plus remote=<url>)
# Exit codes: 2 not in a git repo / no origin remote

git rev-parse --is-inside-work-tree >/dev/null 2>&1 || { echo "Not inside a git repository" >&2; exit 2; }
remote=$(git remote get-url origin 2>/dev/null) || { echo "No 'origin' remote found" >&2; exit 2; }

case "$remote" in
    *dev.azure.com*|*.visualstudio.com*) platform=az ;;
    *github.com*)                        platform=gh ;;
    *)                                   platform=unknown ;;
esac

echo "platform=$platform"
echo "remote=$remote"
