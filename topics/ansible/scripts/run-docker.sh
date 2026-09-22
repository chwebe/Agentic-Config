#!/usr/bin/env bash
set -uo pipefail

TARGET_PATH="."

usage() {
  echo "Usage: $(basename "$0") [-t TARGET_PATH] <playbook|lint|galaxy> [args...]" >&2
  echo "  -t  Ansible project directory containing docker-compose.yml. Defaults to ." >&2
  echo "" >&2
  echo "  Brings the ansible container up (docker compose up -d), runs the requested" >&2
  echo "  command inside it, then tears it down (docker compose down) when done." >&2
  echo "" >&2
  echo "  e.g.: $(basename "$0") -t ~/projects/my-playbooks playbook site.yml" >&2
  echo "        $(basename "$0") lint site.yml" >&2
  echo "        $(basename "$0") galaxy role init my_role" >&2
  exit 1
}

while getopts ":t:h" opt; do
  case "$opt" in
    t) TARGET_PATH="$OPTARG" ;;
    h) usage ;;
    *) usage ;;
  esac
done
shift $((OPTIND - 1))

[ $# -ge 1 ] || usage

subcommand="$1"
shift

case "$subcommand" in
  playbook) ansible_cmd="ansible-playbook" ;;
  lint) ansible_cmd="ansible-lint" ;;
  galaxy) ansible_cmd="ansible-galaxy" ;;
  *)
    echo "error: unknown command '$subcommand' (expected playbook, lint, or galaxy)" >&2
    usage
    ;;
esac

if ! command -v docker &>/dev/null; then
  echo "error: docker is not installed" >&2
  exit 1
fi

if docker compose version &>/dev/null; then
  COMPOSE_CMD=(docker compose)
elif command -v docker-compose &>/dev/null; then
  COMPOSE_CMD=(docker-compose)
else
  echo "error: neither 'docker compose' nor 'docker-compose' is available" >&2
  exit 1
fi

if [ ! -f "$TARGET_PATH/docker-compose.yml" ]; then
  echo "error: no docker-compose.yml found in '$TARGET_PATH' (run setup-docker.sh first)" >&2
  exit 1
fi

echo "==> ${COMPOSE_CMD[*]} up -d"
(cd "$TARGET_PATH" && "${COMPOSE_CMD[@]}" up -d)

echo "==> ${COMPOSE_CMD[*]} exec ansible $ansible_cmd $*"
(cd "$TARGET_PATH" && "${COMPOSE_CMD[@]}" exec ansible "$ansible_cmd" "$@")
exit_code=$?

echo "==> ${COMPOSE_CMD[*]} down"
(cd "$TARGET_PATH" && "${COMPOSE_CMD[@]}" down)

exit "$exit_code"
