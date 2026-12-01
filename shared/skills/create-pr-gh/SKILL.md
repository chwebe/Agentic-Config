---
name: create-pr-gh
description: GitHub backend of the create-pr skill (gh CLI). Invoked by create-pr once it has detected a GitHub remote; not for direct use. Do not load for generic "create a PR" requests, use create-pr instead.
---

# /create-pr-gh

Creates a GitHub Pull Request from the current branch.

Usage: `/create-pr-gh [--trust] [--target <branch>] [--draft] [--reviewers a,b] [--labels x,y]`

- `--trust`: skip every confirmation (context, PR text approval, final summary) and create the PR directly. Never overrides the safety refusals below.
- `--target <branch>`: target branch. Default: the repo default branch.
- `--draft`: create the PR as a draft.
- `--reviewers a,b`: GitHub logins (or `org/team`).
- `--labels x,y`: existing labels to apply.

## The core rule

**Nothing touches GitHub before the user has seen and approved the PR title and description.** That covers every `gh` call, read-only ones included. Only `--trust` lifts this gate. Phases A and B are local only.

Helper: `bash ~/.claude/skills/create-pr-gh/scripts/create-pr-gh.sh` (modes `local` and `remote`).

## Phase A — local only (no `gh`, no network)

1. Run `create-pr-gh.sh local`. It prints `repo` (owner/name), `source_branch`, `default_branch`, and a `warning=` line if the working tree is dirty.
   - Exit 3 (origin is not GitHub) → tell the user, stop.
   - Exit 2 or 4 → show the message and stop.
2. Branches: source = `source_branch`; target = `--target` or `default_branch`.
   - **Refuse** if source equals target ("switch to a feature branch first").
   - If there is a `warning=`, tell the user the uncommitted changes will not be part of the PR.
3. Draft the content by invoking the `pr-description` skill with the target branch. Keep its **Title** and body. Save the body to a scratchpad file (never inline multi-line markdown in a shell argument).
   - If `pr-description` finds no commits ahead of the target, tell the user there is nothing to open a PR for, and stop.
4. Collect the optional extras. Skip every question already answered by a flag, and in `--trust` mode ask nothing:
   - Draft? (yes/no)
   - Reviewers (optional, GitHub logins)
   - Labels (optional)

## Phase B — approval gate (skipped by `--trust`)

5. Show everything that will be created, in one block, and wait for approval:

   ```
   ┌─ PULL REQUEST ───────────────────────────────────┐
   Repository   : <owner/repo>
   Branches     : <source> -> <target>
   Draft        : yes|no
   Reviewers    : <list or none>
   Labels       : <list or none>
   Title        : <title>

   <full description>
   └──────────────────────────────────────────────────┘
   ```

   The user can change any field. After every edit, show the block again. Proceed only on explicit approval.

## Phase C — GitHub (only after approval, or with `--trust`)

6. Run `create-pr-gh.sh remote <owner/repo> <source> <target>`. Show the stderr message on failure and stop; never try to fix silently:
   - 10 `gh` missing, 12 not logged in → give the exact command printed.
   - 13 source branch not pushed → offer `git push -u origin <source>` and run it **only after the user agrees**, then rerun step 6. In `--trust` mode just fail with the command: pushing is outward-facing.
   - 14 an open PR already exists → show its link and stop. Do not create a second PR.
7. Create the PR:

   ```bash
   gh pr create --repo <owner/repo> --head <source> --base <target> \
     --title "<title>" --body-file <body-file> \
     [--draft] [--reviewer a,b] [--label x,y]
   ```

   `gh` prints the PR URL.
8. Report the full PR URL in plain text, in every mode including `--trust`. If a reviewer or label was rejected by `gh`, say so and ask for a correction.

## Rules

- `--trust` never overrides: source equals target, branch not pushed, existing open PR, gh missing or not logged in, non-GitHub remote.
- No AI attribution line in the PR description (same rule as `pr-description`).
- Do not store tokens, repos or reviewers anywhere: everything is derived on each run.
- Do not close, merge or edit an existing PR unless the user asks.
