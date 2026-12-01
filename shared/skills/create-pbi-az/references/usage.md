# create-pbi-az: Create Azure DevOps PBIs from Claude Code

A skill that creates a **Product Backlog Item** (PBI) in a fixed Azure DevOps project and team backlog. You give a rough idea, Claude drafts the title, description and acceptance criteria, you approve, and the PBI is created.

## Prerequisites

| Tool | Check | Install |
|------|-------|---------|
| `az` CLI | `az --version` | https://learn.microsoft.com/cli/azure/install-azure-cli |
| `azure-devops` extension | `az extension show --name azure-devops` | `az extension add --name azure-devops` |
| Azure login | `az account show` | `az login` |
| `jq` | `jq --version` | `sudo apt install jq` |

Install the skill with `bash setup.sh` (symlinks it into `~/.claude/skills/` and `~/.claude/commands/`).

## Quick start

```
/create-pbi-az Upgrade Key Vault API versions before the 2027-02-27 retirement
```

1. Claude loads your profile and resolves the iteration (local only, no `az` call).
2. Claude drafts the PBI and shows it in an approval block.
3. You approve or ask for changes. **Nothing is sent to Azure DevOps before you approve.**
4. Claude creates the PBI and prints its ID and URL.

You can also paste structured text (a retirement notice, a ticket, a table row): Claude extracts the facts and drafts from them.

## Options

```
/create-pbi-az [--trust] [--profile <name>] [--sprint <node>] [--parent <id>] [--tags a;b] [--effort <n>] <rough idea>
```

| Option | Effect |
|--------|--------|
| `--trust` | Skip the approval gate and create directly. Never overrides a missing profile, an invalid or missing required field, a missing `az`, or a failed login. |
| `--profile <name>` | Use another profile than `default_profile`. |
| `--sprint <node>` | Sprint node under the profile's iteration path (`S8` gives `<path>\S8`). |
| `--parent <id>` | Link the PBI to a parent Feature or Epic. |
| `--tags a;b` | Set `System.Tags`. |
| `--effort <n>` | Set `Microsoft.VSTS.Scheduling.Effort`. |

The PBI is never assigned to anyone, and State is left at the type's default.

## Configuration

Configuration is layered. Higher layers override lower ones:

1. CLI flags
2. `<git root>/.create-pbi-az.json` (repo-local)
3. `~/.config/create-pbi-az/profiles.json` (your user config; override the path with `$CREATE_PBI_CONFIG`)
4. `shared/skills/create-pbi-az/defaults.json` (shipped, neutral: no org, project or team)

The repo holds no real organization, project or team name. Those live in your user config.

### Profile example

```json
{
  "default_profile": "default",
  "profiles": {
    "default": {
      "org_url": "https://dev.azure.com/<org>",
      "project": "<project>",
      "team": "<team>",
      "type": "Product Backlog Item",
      "area_path": "<project>\\<team>",
      "iteration": {"mode": "fixed", "path": "<project>\\<release>"},
      "fields": [
        {"label": "Nature", "ref": "Custom.Nature", "required": true,
         "default": "2. Product Evolution",
         "allowed_values": ["1. Innovation", "2. Product Evolution"]}
      ]
    }
  }
}
```

| Key | Meaning |
|-----|---------|
| `org_url`, `project`, `team` | Target backlog. |
| `type` | Work item type (`Product Backlog Item` for Scrum). |
| `area_path` | Area Path of the team backlog. |
| `iteration.mode` | `fixed` (use `path`), `current` (team's current sprint; `path` is the parent for `--sprint`), `backlog` (project root, unscheduled). |
| `fields` | Extra or overriding fields, merged by `ref` on top of the baseline. |

### Fields

The shipped baseline is Title, Description, Acceptance Criteria, Priority (default `2`) and Value Area (default `Business`). A profile adds project-specific fields. Each field has:

| Key | Meaning |
|-----|---------|
| `label` | Name shown at the approval gate. |
| `ref` | Azure DevOps reference name (for example `Custom.Nature`). |
| `required` | Creation is refused if the field has no value and no default. |
| `default` | Value used when none is given. |
| `allowed_values` | Exact accepted strings. The script rejects anything else before calling `az`. |

### Picklist values

The API does not expose picklist values, and the stored strings can differ from what people say. For example, `Maintenance` is stored as `4. Maintenance`, and `Maintenance` alone is rejected by Azure DevOps. To read the real values, Claude can run a read-only query on existing work items (after you agree):

```bash
az boards query --organization <org_url> --project <project> \
  --wiql "SELECT [System.Id],[<ref>] FROM WorkItems WHERE [System.WorkItemType]='<type>' AND [<ref>] <> ''"
```

Group the results by value and copy the strings exactly into `allowed_values`.

## Setting up a new project or team

1. Create a profile in `~/.config/create-pbi-az/profiles.json` with the org, project, team, area path and iteration.
2. Run `create-pbi-az.sh discover <org_url> <project>` to list the required and custom fields of the type with their reference names and defaults (read-only).
3. Add the custom fields to the profile's `fields`, with `allowed_values` verified as described above.
4. Use it with `--profile <name>`.

If the profile is missing or incomplete, Claude does not guess: it asks you for the missing values and offers to save them as a profile.

## The helper script

`~/.claude/skills/create-pbi-az/scripts/create-pbi-az.sh`

| Mode | Calls Azure DevOps? | Purpose |
|------|--------------------|---------|
| `config [profile]` | No | Print the merged profile as JSON. |
| `preflight <org-url>` | No (local checks) | Check `az`, the extension and the login. |
| `iteration [profile] [sprint]` | Only in `current` mode without a sprint | Resolve the iteration path. |
| `discover <org-url> <project> [type]` | Yes (read-only) | Print the required and custom fields. |
| `create <profile> <payload.json>` | Yes (writes) | Validate the payload, create the PBI, optionally link the parent. |

The `create` payload:

```json
{"title": "...", "area_path": "<area>", "iteration_path": "<path>",
 "fields": {"System.Description": "<html>", "Microsoft.VSTS.Common.AcceptanceCriteria": "<html>",
            "Custom.Nature": "4. Maintenance"},
 "parent": 1234}
```

Description and Acceptance Criteria are sent as HTML. Claude drafts them in Markdown and converts them.

## Exit codes

| Code | Meaning | What to do |
|------|---------|------------|
| 2 | Bad usage or invalid payload JSON | Check the command or payload. |
| 5 | Profile not found or target incomplete | Fill `org_url`, `project`, `team`, `area_path` in the profile. |
| 6 | `jq` missing | Install `jq`. |
| 10 | `az` missing | Install the Azure CLI. |
| 11 | `azure-devops` extension missing | `az extension add --name azure-devops` |
| 12 | Not logged in | `az login` |
| 15 | Required field missing | Provide a value for the field named in the message. |
| 16 | Value not in `allowed_values` | Pick one of the allowed values shown. |
| 17 | Iteration could not be resolved | Use mode `fixed` or `backlog`, or pass `--sprint`. |

## Troubleshooting

- **"The field 'X' contains the value 'Y' that is not in the list of supported values"**: `allowed_values` in your profile are out of sync with the server. Read the real values (see Picklist values), fix the profile, and retry.
- **Exit 17 in `current` mode**: the team has no current sprint. Use `fixed` or `backlog`, or `--sprint <node>`.
- **A parent link warning**: the PBI was created but linking the parent failed. Add the link in the Azure DevOps UI.
- **Wrong target created**: check `create-pbi-az.sh config` first; it prints the merged profile that will be used.

## Safety rules

- No `az` call, read-only ones included, happens before you approve the full PBI. Only `--trust` lifts this gate.
- Picklist values are never invented: Claude proposes one from the allowed list, falling back to the field's default.
- The ID and the full URL of the created PBI are always reported, including in `--trust` mode.
