#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

TARGET_PATH="."
PYTHON_VERSION="3.14"
ALPINE_VERSION="3.23"
ANSIBLE_VERSION="13.2.0"
ANSIBLE_LINT_VERSION=""
ANSIBLE_DIR="./ANSIBLE"
SSH_DIR="$HOME/.ssh"
FORCE=""

usage() {
  echo "Usage: $(basename "$0") [-t TARGET_PATH] [-p PYTHON_VERSION] [-A ALPINE_VERSION] [-a ANSIBLE_VERSION] [-l ANSIBLE_LINT_VERSION] [-w ANSIBLE_DIR] [-s SSH_DIR] [-f]" >&2
  echo "  -t  Ansible project directory to set up the docker env in. Defaults to ." >&2
  echo "  -p  Python version for the image (e.g. 3.12). Defaults to $PYTHON_VERSION" >&2
  echo "  -A  Alpine version for the base image (e.g. 3.20). Defaults to $ALPINE_VERSION" >&2
  echo "  -a  Ansible version to install (e.g. 9.5.1). Defaults to $ANSIBLE_VERSION" >&2
  echo "  -l  ansible-lint version to install. Defaults to latest" >&2
  echo "  -w  Host directory mounted to /etc/ansible. Defaults to $ANSIBLE_DIR (relative to TARGET_PATH)" >&2
  echo "  -s  Host directory mounted read-only to /home/ansible/.ssh. Defaults to $SSH_DIR" >&2
  echo "  -f  Overwrite existing Dockerfile/docker-compose.yml/.env without asking" >&2
  echo "" >&2
  echo "  e.g.: $(basename "$0") -t ~/projects/my-playbooks -p 3.12 -a 9.5.1" >&2
  exit 1
}

while getopts ":t:p:A:a:l:w:s:fh" opt; do
  case "$opt" in
    t) TARGET_PATH="$OPTARG" ;;
    p) PYTHON_VERSION="$OPTARG" ;;
    A) ALPINE_VERSION="$OPTARG" ;;
    a) ANSIBLE_VERSION="$OPTARG" ;;
    l) ANSIBLE_LINT_VERSION="$OPTARG" ;;
    w) ANSIBLE_DIR="$OPTARG" ;;
    s) SSH_DIR="$OPTARG" ;;
    f) FORCE="1" ;;
    h) usage ;;
    *) usage ;;
  esac
done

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

if [ ! -d "$TARGET_PATH" ]; then
  echo "error: target path '$TARGET_PATH' does not exist" >&2
  exit 1
fi

dockerfile="$TARGET_PATH/Dockerfile"
compose_file="$TARGET_PATH/docker-compose.yml"
env_file="$TARGET_PATH/.env"
run_docker_src="$SCRIPT_DIR/run-docker.sh"
run_docker_dest="$TARGET_PATH/run-docker.sh"

if [ ! -f "$run_docker_src" ]; then
  echo "error: run-docker.sh not found next to $(basename "$0") at $run_docker_src" >&2
  exit 1
fi

for f in "$dockerfile" "$compose_file" "$env_file" "$run_docker_dest"; do
  if [ -e "$f" ] && [ -z "$FORCE" ]; then
    read -r -p "'$f' already exists. Overwrite? [y/N] " reply
    case "$reply" in
      y|Y|yes|YES) ;;
      *) echo "aborted." >&2; exit 1 ;;
    esac
  fi
done

if [[ "$ANSIBLE_DIR" = /* ]]; then
  mkdir -p "$ANSIBLE_DIR"
else
  mkdir -p "$TARGET_PATH/$ANSIBLE_DIR"
fi

echo "==> Writing $dockerfile"
cat >"$dockerfile" <<'EOF'
ARG PYTHON_VERSION
ARG ALPINE_VERSION
FROM python:${PYTHON_VERSION}-alpine${ALPINE_VERSION}

ARG ANSIBLE_VERSION
ARG ANSIBLE_LINT_VERSION

RUN apk add --no-cache --virtual .build-deps gcc musl-dev libffi-dev openssl-dev cargo && \
    pip install --no-cache-dir \
      ansible==${ANSIBLE_VERSION} \
      ansible-lint${ANSIBLE_LINT_VERSION:+==${ANSIBLE_LINT_VERSION}} && \
    apk del .build-deps && \
    apk add --no-cache curl openssh-client && \
    addgroup -g 1000 ansible && \
    adduser -D -u 1000 -G ansible -h /home/ansible -s /bin/sh ansible

ENV HOME=/home/ansible
WORKDIR /etc/ansible
USER ansible
EOF

echo "==> Writing $compose_file"
cat >"$compose_file" <<'EOF'
services:
  ansible:
    build:
      context: .
      args:
        PYTHON_VERSION: ${PYTHON_VERSION}
        ALPINE_VERSION: ${ALPINE_VERSION}
        ANSIBLE_VERSION: ${ANSIBLE_VERSION}
        ANSIBLE_LINT_VERSION: ${ANSIBLE_LINT_VERSION}
    container_name: ansible
    image: ansible:${ANSIBLE_VERSION}-py${PYTHON_VERSION}
    volumes:
      - ${ANSIBLE_DIR}:/etc/ansible
      - ${SSH_DIR}:/home/ansible/.ssh:ro
    working_dir: /etc/ansible
    user: "1000:1000"
    entrypoint: ["/bin/sh", "-c", "tail -f /dev/null"]
EOF

echo "==> Writing $env_file"
cat >"$env_file" <<EOF
PYTHON_VERSION=$PYTHON_VERSION
ALPINE_VERSION=$ALPINE_VERSION
ANSIBLE_VERSION=$ANSIBLE_VERSION
ANSIBLE_LINT_VERSION=$ANSIBLE_LINT_VERSION
ANSIBLE_DIR=$ANSIBLE_DIR
SSH_DIR=$SSH_DIR
EOF

echo "==> Copying $run_docker_dest"
cp "$run_docker_src" "$run_docker_dest"
chmod +x "$run_docker_dest"

echo "==> Building image (${COMPOSE_CMD[*]} build)"
(cd "$TARGET_PATH" && "${COMPOSE_CMD[@]}" build)

echo ""
echo "done. Run ansible via: $run_docker_dest <playbook|lint|galaxy> [args...]"
echo "  e.g.: $run_docker_dest -t $TARGET_PATH lint site.yml"
