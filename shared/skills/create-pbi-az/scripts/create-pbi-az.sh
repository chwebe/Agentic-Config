#!/usr/bin/env bash
set -euo pipefail

# Helper for the create-pbi-az skill (Azure DevOps Product Backlog Items).
#
# Usage:
#   create-pbi-az.sh config [profile]
#       Local only (no az, no network). Prints the merged profile as JSON.
#       Layers, lowest to highest priority: shipped defaults.json,
#       ~/.config/create-pbi-az/profiles.json (or $CREATE_PBI_CONFIG),
#       <git root>/.create-pbi-az.json. Profile fields are merged by `ref`.
#   create-pbi-az.sh preflight <org-url>
#       Checks az, the azure-devops extension and the login.
#   create-pbi-az.sh iteration [profile] [sprint]
#       Resolves the iteration path for the profile (modes: fixed, current,
#       backlog). `sprint` appends a child node to the profile path.
#   create-pbi-az.sh discover <org-url> <project> [type]
#       Prints the fields of the work item type as a draft `fields` array
#       (required fields, defaults). Picklist values are not exposed by the API.
#   create-pbi-az.sh create <profile> <payload.json>
#       Validates the payload against the profile, then creates the PBI.
#       Payload: {"title","area_path","iteration_path","fields":{ref:value},"parent":id}
#
# Errors go to stderr with an exit code:
#   2 bad usage   5 profile not found / target incomplete   6 jq missing
#   10 az missing  11 azure-devops extension missing  12 not logged in
#   15 required field missing   16 value not in allowed_values
#   17 iteration could not be resolved

die() { local code="$1"; shift; echo "$*" >&2; exit "$code"; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEFAULTS="$SCRIPT_DIR/../defaults.json"
USER_CFG="${CREATE_PBI_CONFIG:-$HOME/.config/create-pbi-az/profiles.json}"

command -v jq >/dev/null 2>&1 || die 6 "jq not found. Install it (e.g. sudo apt install jq)"

load_config() {
    local profile="${1:-}" files=("$DEFAULTS") root
    [ -f "$USER_CFG" ] && files+=("$USER_CFG")
    root=$(git rev-parse --show-toplevel 2>/dev/null || true)
    [ -n "$root" ] && [ -f "$root/.create-pbi-az.json" ] && files+=("$root/.create-pbi-az.json")
    jq -s --arg p "$profile" '
      . as $L
      | ($L | map(.default_profile // empty) | last) as $dp
      | (if $p == "" then $dp else $p end) as $name
      | ($L | map(.profiles[$name] // empty)) as $ps
      | if ($ps | length) == 0 then error("profile not found: " + $name) else . end
      | (reduce $ps[] as $x ({}; . * ($x | del(.fields)))) as $merged
      | (reduce (($L[0].baseline_fields // []) + ($ps | map(.fields // []) | add))[] as $f
          ({}; .[$f.ref] = ((.[$f.ref] // {}) * $f)) | [.[]]) as $fields
      | $merged + {profile: $name, fields: $fields}' "${files[@]}" 2>&1
}

need_config() {
    local out
    out=$(load_config "${1:-}") || die 5 "$out"
    echo "$out"
}

check_target() {
    local cfg="$1" k
    for k in org_url project team area_path; do
        [ -n "$(jq -r --arg k "$k" '.[$k] // ""' <<<"$cfg")" ] \
            || die 5 "Profile '$(jq -r .profile <<<"$cfg")' has no '$k'. Edit $USER_CFG or run: create-pbi-az.sh discover"
    done
}

mode_preflight() {
    [ "$#" -eq 1 ] || die 2 "Usage: create-pbi-az.sh preflight <org-url>"
    command -v az >/dev/null 2>&1 || die 10 "az CLI not found. Install it: https://learn.microsoft.com/cli/azure/install-azure-cli"
    az extension show --name azure-devops >/dev/null 2>&1 \
        || die 11 "azure-devops extension missing. Run: az extension add --name azure-devops"
    az account show >/dev/null 2>&1 || die 12 "Not logged in to az. Run: az login"
    echo "az=ok"
}

mode_iteration() {
    local cfg mode path sprint="${2:-}"
    cfg=$(need_config "${1:-}")
    check_target "$cfg"
    mode=$(jq -r '.iteration.mode // "backlog"' <<<"$cfg")
    path=$(jq -r '.iteration.path // ""' <<<"$cfg")
    case "$mode" in
        backlog) echo "iteration_path=$(jq -r .project <<<"$cfg")" ;;
        fixed)
            [ -n "$path" ] || die 17 "iteration.mode is fixed but iteration.path is empty"
            [ -n "$sprint" ] && path="$path\\$sprint"
            echo "iteration_path=$path" ;;
        current)
            if [ -n "$sprint" ]; then
                [ -n "$path" ] || die 17 "--sprint needs iteration.path (the parent node of the sprints)"
                echo "iteration_path=$path\\$sprint"
            else
                local org project team cur
                org=$(jq -r .org_url <<<"$cfg"); project=$(jq -r .project <<<"$cfg"); team=$(jq -r .team <<<"$cfg")
                cur=$(az devops invoke --area work --resource iterations \
                    --route-parameters project="$project" team="$team" \
                    --query-parameters '$timeframe=current' \
                    --organization "$org" --api-version 7.1 --query "value[0].path" -o tsv 2>/dev/null || true)
                [ -n "$cur" ] && [ "$cur" != "None" ] || die 17 "No current iteration for team '$team'. Use mode fixed/backlog or pass --sprint"
                echo "iteration_path=$cur"
            fi ;;
        *) die 17 "Unknown iteration.mode: $mode (expected fixed, current, backlog)" ;;
    esac
}

mode_discover() {
    [ "$#" -ge 2 ] || die 2 "Usage: create-pbi-az.sh discover <org-url> <project> [type]"
    local org="$1" project="$2" type="${3:-Product Backlog Item}"
    mode_preflight "$org" >/dev/null
    az devops invoke --area wit --resource workitemtypes \
        --route-parameters project="$project" type="$type" \
        --query-parameters '$expand=fields' --organization "$org" --api-version 7.1 -o json \
      | jq '[.fields[]
             | select(.alwaysRequired or (.referenceName | startswith("Custom.")))
             | select(.referenceName | test("^System\\.(AreaId|IterationId|State)$") | not)
             | {label: .name, ref: .referenceName, required: .alwaysRequired,
                default: .defaultValue, format: "text"}]'
}

mode_create() {
    [ "$#" -eq 2 ] || die 2 "Usage: create-pbi-az.sh create <profile> <payload.json>"
    local cfg payload="$2" missing bad
    cfg=$(need_config "$1")
    check_target "$cfg"
    jq -e . "$payload" >/dev/null 2>&1 || die 2 "Payload is not valid JSON: $payload"

    # Required fields: Title, area and iteration live at the top level of the payload.
    missing=$(jq -r --slurpfile p "$payload" '
      ($p[0].fields // {}) as $v
      | [.fields[] | select(.required) | select(.ref != "System.Title")
         | select((($v[.ref] // .default) // "") == "") | .label] | join(", ")' <<<"$cfg")
    [ -n "$(jq -r '.title // ""' "$payload")" ] || missing="Title${missing:+, $missing}"
    [ -n "$(jq -r '.iteration_path // ""' "$payload")" ] || missing="${missing:+$missing, }Iteration"
    [ -z "$missing" ] || die 15 "Missing required field(s): $missing"

    bad=$(jq -r --slurpfile p "$payload" '
      ($p[0].fields // {}) as $v
      | [.fields[] | select(.allowed_values) | . as $f | ($v[.ref] // .default) as $x
         | select($x != null and ($f.allowed_values | index($x)) == null)
         | "\(.label)=\($x) (allowed: \(.allowed_values | join(", ")))"] | join("; ")' <<<"$cfg")
    [ -z "$bad" ] || die 16 "Value not allowed: $bad"

    command -v az >/dev/null 2>&1 || die 10 "az CLI not found"
    local org project type area iter title
    org=$(jq -r .org_url <<<"$cfg"); project=$(jq -r .project <<<"$cfg"); type=$(jq -r .type <<<"$cfg")
    mode_preflight "$org" >/dev/null
    title=$(jq -r .title "$payload")
    area=$(jq -r '.area_path // empty' "$payload"); [ -n "$area" ] || area=$(jq -r .area_path <<<"$cfg")
    iter=$(jq -r .iteration_path "$payload")

    # Field map = profile defaults overridden by payload values; the empty ones are dropped.
    local args=() line
    while IFS= read -r line; do args+=("$line"); done < <(jq -r --slurpfile p "$payload" '
      ($p[0].fields // {}) as $v
      | ([.fields[] | select(.default != null) | {key: .ref, value: .default}] | from_entries) + $v
      | to_entries[] | select(.key != "System.Title" and (.value | tostring) != "")
      | "\(.key)=\(.value)"' <<<"$cfg")

    local id
    id=$(az boards work-item create --organization "$org" --project "$project" --type "$type" \
        --title "$title" --area "$area" --iteration "$iter" \
        ${args[@]+--fields "${args[@]}"} --query id -o tsv)
    [ -n "$id" ] || die 1 "work item creation returned no id"

    local parent
    parent=$(jq -r '.parent // empty' "$payload")
    if [ -n "$parent" ]; then
        az boards work-item relation add --organization "$org" --id "$id" \
            --relation-type parent --target-id "$parent" -o none \
            || echo "warning=PBI $id created but linking parent $parent failed" >&2
    fi

    echo "id=$id"
    echo "url=$org/${project// /%20}/_workitems/edit/$id"
}

case "${1:-}" in
    config)    shift; need_config "${1:-}" ;;
    preflight) shift; mode_preflight "$@" ;;
    iteration) shift; mode_iteration "$@" ;;
    discover)  shift; mode_discover "$@" ;;
    create)    shift; mode_create "$@" ;;
    *) die 2 "Usage: create-pbi-az.sh config|preflight|iteration|discover|create ..." ;;
esac
