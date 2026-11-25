---
name: create-pr-az
description: Azure DevOps backend of the create-pr skill (az CLI). Invoked by create-pr once it has detected an Azure DevOps remote; not for direct use. Do not load for generic "create a PR" requests, use create-pr instead.
---

# /create-pr-az

Creates an Azure DevOps Pull Request from the current branch, for any project, repo and branch.

Usage: `/create-pr-az [--trust] [--target <branch>] [--draft] [--reviewers a,b] [--work-items 1,2]`

- `--trust`: skip every confirmation (context, PR text approval, final summary) and create the PR directly. Never overrides the safety refusals below.
- `--target <branch>`: target branch. Default: the repo default branch (`main` or `master`).
- `--draft`: create the PR as a draft.
- `--reviewers a,b`: reviewers, by email or full name.
- `--work-items 1,2`: Azure Boards work item IDs to link.

## The core rule

**Nothing touches Azure DevOps before the user has seen and approved the PR title and description.** That covers every `az` call, read-only ones included (`az account show`, `az repos pr list`, ...). Only `--trust` lifts this gate. Phases A and B are local only.

Helper: `bash ~/.claude/skills/create-pr-az/scripts/create-pr-az.sh` (modes `local` and `remote`).

## Phase A — local only (no `az`, no network)

1. Run `create-pr-az.sh local`. It prints `org_url`, `project`, `repo`, `source_branch`, `default_branch`, and a `warning=` line if the working tree is dirty.
   - Exit 3 (origin is not Azure DevOps) → tell the user, stop (or ask for org/project/repo explicitly if they want to continue).
   - Exit 2 or 4 → show the message and stop.
2. Branches: source = `source_branch`; target = `--target` or `default_branch`.
   - **Refuse** if source equals target ("switch to a feature branch first").
   - If there is a `warning=`, tell the user the uncommitted changes will not be part of the PR.
3. Draft the content by invoking the `pr-description` skill with the target branch. Keep its **Title** and body. Save the body to a scratchpad file (never inline multi-line markdown in a shell argument).
   - If `pr-description` finds no commits ahead of the target, tell the user there is nothing to open a PR for, and stop.
4. Collect the optional extras. Skip every question already answered by a flag, and in `--trust` mode ask nothing:
   - Draft? (yes/no)
   - Work item IDs (optional, skip allowed)
   - **Reviewers** (optional, skip allowed). Ask: "Reviewers? Give an email or full name for each (comma-separated), or skip."

## Phase B — approval gate (skipped by `--trust`)

5. Show everything that will be created, in one block, and wait for approval:

   ```
   ┌─ PULL REQUEST ───────────────────────────────────┐
   Organization : <org_url>
   Project/Repo : <project> / <repo>
   Branches     : <source> -> <target>
   Draft        : yes|no
   Reviewers    : <list or none>
   Work items   : <list or none>
   Title        : <title>

   <full description>
   └──────────────────────────────────────────────────┘
   ```

   The user can change any field. After every edit, show the block again. Proceed only on explicit approval. No `az` command has run at this point.

## Phase C — Azure DevOps (only after approval, or with `--trust`)

6. Run `create-pr-az.sh remote <org_url> <project> <repo> <source> <target>`. Show the stderr message on failure and stop; never try to fix silently:
   - 10 `az` missing, 11 `azure-devops` extension missing, 12 not logged in → give the exact command printed.
   - 13 source branch not pushed → offer `git push -u origin <source>` and run it **only after the user agrees**, then rerun step 6. This applies in `--trust` mode too: pushing is outward-facing, so in trust mode just fail with the command.
   - 14 an active PR already exists → show its link and stop. Do not create a second PR.
7. Create the PR:

   ```bash
   az repos pr create --organization <org_url> --project "<project>" --repository "<repo>" \
     --source-branch <source> --target-branch <target> --title "<title>" \
     --description "$(cat <body-file>)" [--draft true] [--work-items <ids>] \
     --query "{id:pullRequestId,status:status}" -o json
   ```

8. Reviewers (if any), one `az repos pr reviewer add --organization <org_url> --project "<project>" --id <id> --reviewers <email-or-name> ...` call.
9. Verify: `az repos pr show --organization <org_url> --id <id> --query "reviewers[].displayName" -o tsv`. Compare with the requested reviewers. For each one that is missing or ambiguous, say so and ask for the exact email.
10. Report the PR id, status, and the full PR URL in plain text, not only as a markdown label: `<org_url>/<project>/_git/<repo>/pullrequest/<id>` (URL-encode spaces in the project name). Always include the URL, in every mode including `--trust`.

## Rules

- `--trust` never overrides: source equals target, branch not pushed, existing active PR, az missing or not logged in, non-Azure-DevOps remote.
- Reviewer lookup: prefer email. If a full name matches several identities, ask which one.
- No AI attribution line in the PR description (same rule as `pr-description`).
- Do not store tokens, org names or reviewers anywhere: everything is derived on each run.
- Do not abandon, complete or edit an existing PR unless the user asks.
