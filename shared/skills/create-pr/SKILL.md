---
name: create-pr
description: Create a Pull Request for the current branch, on Azure DevOps or GitHub. Use when the user asks to create, open or raise a PR/pull request. Detects the platform from the git remote and delegates to create-pr-az or create-pr-gh.
---

# /create-pr

Router: picks the right backend for the `origin` remote and hands over. It does nothing else.

Usage: `/create-pr [flags]` — all flags are forwarded unchanged to the backend (`--trust`, `--target`, `--draft`, `--reviewers`, ...).

## Steps

1. Run `bash ~/.claude/skills/create-pr/scripts/create-pr.sh` (local only, no network). It prints `platform=az|gh|unknown`.
2. Delegate by invoking the matching skill with the user's flags:
   - `platform=az` → skill `create-pr-az` (Azure DevOps, `az` CLI)
   - `platform=gh` → skill `create-pr-gh` (GitHub, `gh` CLI)
   - `platform=unknown` → tell the user the remote is neither Azure DevOps nor GitHub, show it, and ask which backend to use (or stop).
3. Exit 2 → show the message and stop.

Do not run any PR logic here: approval gates, drafting and creation all live in the backend skills.
