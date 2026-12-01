---
name: pr-description
description: Write the title and body of a Pull Request from the git history between the current branch and main. Use whenever the user asks for a PR description, PR text, PR summary or PR title, or wants to summarize or write up their branch/commits/changes for review, even if they do not say "PR". Only produces text; never creates the PR (use create-pr for that).
---

# /pr-description

Generates a Pull Request title and description from the commits and diff between the current branch and its base branch (default `main`).

Usage: `/pr-description [base-branch]`

---

## Steps

1. Collect the git context:
   ```bash
   bash ~/.claude/skills/pr-description/scripts/pr-description.sh [base-branch]
   ```

   - **Exit 0** — output contains the branch, commits, file stats and diff. Continue.
   - **Exit 3** — no commits ahead of the base. Tell the user there is nothing to describe.
   - **Other non-zero** — show the error and ask which base branch to use.

   If the output has a `## Warning` section, mention the uncommitted changes to the user.

2. Write the PR text **in English**, using the commits as the primary source and the diff to confirm what actually changed. Do not invent motivation: if the *why* is not visible in commit messages or code, leave it out or ask.

   Format:

   ```markdown
   **Title:** <conventional-commit style, e.g. feat(scope): description — under 70 chars>

   ## Summary
   <1–3 sentences: what this PR does and why>

   ## Changes
   - <grouped by theme, not one bullet per commit>

   ## Notes for reviewers
   <only if relevant: breaking changes, migrations, risky areas, follow-ups>
   ```

   Rules:
   - The title follows the Conventional Commits convention; pick the type from the dominant change.
   - Omit `Notes for reviewers` when empty; don't pad.
   - Do not add a "Generated with Claude Code" line or any AI attribution.
   - Reference issue/ticket numbers only if they appear in the branch name or commits.

3. Print the result in a single markdown block the user can copy. Do not create the PR or push anything. Offer `gh pr create --title ... --body ...` only if the user asks.
