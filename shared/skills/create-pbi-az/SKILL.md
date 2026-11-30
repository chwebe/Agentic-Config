---
name: create-pbi-az
description: Create a Product Backlog Item (PBI) on an Azure DevOps team backlog (az CLI). Use when the user asks to create, add or file a PBI, backlog item or user story in Azure DevOps. Drafts the title, description and acceptance criteria from a rough idea, then creates it in the project and team configured in a profile.
---

# /create-pbi-az

Creates a PBI in a fixed Azure DevOps project/team backlog, described by a profile.

Usage: `/create-pbi-az [--trust] [--profile <name>] [--sprint <node>] [--parent <id>] [--tags a;b] [--effort <n>] <rough idea>`

- `--trust`: skip the approval gate and create directly. Never overrides the refusals below.
- `--profile <name>`: profile to use. Default: the `default_profile` of the config.
- `--sprint <node>`: sprint node under the profile's iteration path (e.g. `S8` -> `<path>\S8`).
- `--parent <id>`: link the PBI to a parent Feature/Epic.
- `--tags a;b`, `--effort <n>`: optional `System.Tags` and `Microsoft.VSTS.Scheduling.Effort`.

Helper: `bash ~/.claude/skills/create-pbi-az/scripts/create-pbi-az.sh` (modes `config`, `preflight`, `iteration`, `discover`, `create`). Requires `jq`, `az` and the `azure-devops` extension.

## Configuration

Layers, lowest to highest priority: shipped `defaults.json`, `~/.config/create-pbi-az/profiles.json` (override with `$CREATE_PBI_CONFIG`), `<git root>/.create-pbi-az.json`, then CLI flags. Profile `fields` are merged by `ref` on top of the shipped baseline (Title, Description, Acceptance Criteria, Priority, Value Area).

```json
{
  "default_profile": "default",
  "profiles": {
    "default": {
      "org_url": "https://dev.azure.com/<org>", "project": "<project>", "team": "<team>",
      "type": "Product Backlog Item", "area_path": "<project>\\<team>",
      "iteration": {"mode": "fixed|current|backlog", "path": "<project>\\<release>"},
      "fields": [{"label": "Nature", "ref": "Custom.Nature", "required": true,
                  "default": "...", "allowed_values": ["..."]}]
    }
  }
}
```

Iteration modes: `fixed` (use `path`), `current` (team's current sprint; `path` is the parent for `--sprint`), `backlog` (project root, unscheduled).

If the profile is missing or incomplete (exit 5), do not guess: ask the user for org, project, team, area path and iteration, offer to save them as a profile in the user config, and for the custom fields suggest `create-pbi-az.sh discover <org> <project>` (read-only `az` call, run only after the user agrees). Picklist values are not exposed by the API: ask the user for them, then verify them against what existing PBIs actually store (read-only, after the user agrees): `az boards query --wiql "SELECT [System.Id],[<ref>] FROM WorkItems WHERE [System.WorkItemType]='<type>' AND [<ref>] <> ''"` and group by value. Stored values can differ from what users say (e.g. a number prefix: `4. Maintenance`, not `Maintenance`); `allowed_values` must hold the exact stored strings, otherwise creation fails with "not in the list of supported values".

## The core rule

**No `az` call (read-only ones included) before the user has seen and approved the full PBI.** Only `--trust` lifts this gate. Steps 1-4 are local only.

## Workflow

1. `create-pbi-az.sh config [profile]` -> merged profile JSON. Exit 5 -> see Configuration.
2. `create-pbi-az.sh iteration [profile] [sprint]` -> `iteration_path=`. For mode `current` without `--sprint` this calls `az`: in non-trust mode, show a placeholder (`<current sprint, resolved at creation>`) at the gate and run it after approval.
3. Draft from the user's idea (skip anything already supplied), in Markdown:
   - **Title**: short, imperative or noun phrase, no trailing period.
   - **Description**: `As a <role>, I want <goal> so that <benefit>.` plus context if useful.
   - **Acceptance Criteria**: bulleted, testable.
   - Every other profile field with `allowed_values` (e.g. Nature): propose one value from the idea, never outside the list; fall back to the field's `default`. Ask only for required fields with neither a clear signal nor a default. Priority, Value Area and similar defaults are not asked unless mentioned.
4. **Approval gate** (skipped by `--trust`): show one block and wait for explicit approval. The user can change any field; re-show after each edit.

   ```
   ┌─ PRODUCT BACKLOG ITEM ───────────────────────────┐
   Organization : <org_url>
   Project/Team : <project> / <team>
   Type         : <type>
   Area         : <area_path>
   Iteration    : <iteration_path>
   <Field label>: <value>      (one line per extra field, e.g. Nature)
   Parent/Tags/Effort: <only if set>
   Title        : <title>

   Description
   <markdown>

   Acceptance Criteria
   <markdown>
   └──────────────────────────────────────────────────┘
   ```
5. After approval (or with `--trust`): `create-pbi-az.sh preflight <org_url>`. Exit 10/11/12 -> show the printed command and stop.
6. Convert Description and Acceptance Criteria from Markdown to simple HTML (`<p>`, `<ul><li>`, `<strong>`, `<code>`; escape `<`, `>`, `&` in text). Write the payload JSON to the scratchpad (never inline multi-line content in a shell argument):

   ```json
   {"title": "...", "area_path": "<area>", "iteration_path": "<path>",
    "fields": {"System.Description": "<html>", "Microsoft.VSTS.Common.AcceptanceCriteria": "<html>",
               "Custom.Nature": "...", "System.Tags": "a; b", "Microsoft.VSTS.Scheduling.Effort": "3"},
    "parent": 1234}
   ```
   `parent` and optional fields are omitted when unset. Profile defaults (Priority, Value Area...) are applied by the script.
7. `create-pbi-az.sh create <profile> <payload.json>`. Show stderr on failure and stop, never fix silently: 15 required field missing (ask the user), 16 value not in `allowed_values` (show the allowed list and ask). If `az` itself rejects a value the profile accepted ("not in the list of supported values"), the profile's `allowed_values` are out of sync with the server: read the real values as described in Configuration, fix the user profile, and retry only with a value the user already approved.
8. Report `id=` and the full `url=` in plain text, in every mode including `--trust`. If the script warned that the parent link failed, say so.

## Rules

- `--trust` never overrides: missing/incomplete profile, invalid or missing required field, `az`/extension missing, not logged in.
- Never assign the PBI to anyone and never set State: the type's defaults apply.
- Never invent a value for a picklist field.
- The repo holds no real org/project/team: those live in the user config.
