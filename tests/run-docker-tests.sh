#!/usr/bin/env bash
# Docker test runner (phase 7). Requires Docker on the operator machine.
# Each agent: fresh Ubuntu 24.04 container with systemd as PID 1,
# privileged; the remote deploy script runs as a no-sudo user (no SSH);
# then the generated sudo script runs as root; then assertions, a second
# idempotent run, an --update run, and a container-restart reboot check.
#
# Usage: tests/run-docker-tests.sh <hermes|openclaw|openhands|all>
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

AGENT="${1:-all}"
case "$AGENT" in
  hermes|openclaw|openhands|all) ;;
  *) echo "usage: $0 <hermes|openclaw|openhands|all>" >&2; exit 2 ;;
esac

command -v docker >/dev/null 2>&1 || {
  echo "ERROR: docker not found. Install Docker on this machine first:" >&2
  if command -v pacman >/dev/null 2>&1; then
    echo "  # CachyOS / Arch:" >&2
    echo "  sudo pacman -S --needed docker docker-compose" >&2
    echo "  sudo systemctl enable --now docker.service" >&2
  else
    echo "  sudo apt update && sudo apt install -y docker.io && sudo systemctl enable --now docker" >&2
  fi
  echo "  sudo usermod -aG docker \$USER   # then re-login" >&2
  exit 1
}

IMAGE="agent-bootstrap-test:24.04"
DOCKER=(docker)
if ! docker info >/dev/null 2>&1; then
  DOCKER=(sudo docker)
fi

run_agent() {
  local agent="$1"
  local name="ab-test-$agent"
  local host="$agent.lan"
  local provider model
  case "$agent" in
    hermes)   provider="anthropic"; model="test-model" ;;
    openclaw) provider="anthropic"; model="test-model" ;;
    openhands) provider="anthropic"; model="test-model" ;;
  esac

  echo "== [$agent] building test image"
  "${DOCKER[@]}" build -t "$IMAGE" -f tests/Dockerfile . >/dev/null

  echo "== [$agent] starting container $name"
  "${DOCKER[@]}" rm -f "$name" >/dev/null 2>&1 || true
  "${DOCKER[@]}" run --privileged -d --name "$name" "$IMAGE" >/dev/null
  # shellcheck disable=SC2064
  if [ "${KEEP_CONTAINER:-0}" != "1" ]; then
    # shellcheck disable=SC2064
    trap "echo '== [$agent] stopping container'; ${DOCKER[*]} rm -f $name >/dev/null 2>&1 || true" EXIT
  else
    echo "KEEP_CONTAINER=1: container $name will be left running on failure/exit"
  fi

  echo "== [$agent] waiting for systemd"
  for _ in $(seq 1 30); do
    if "${DOCKER[@]}" exec "$name" systemctl is-system-running >/dev/null 2>&1; then
      break
    fi
    sleep 2
  done

  echo "== [$agent] staging scripts + skill marker"
  "${DOCKER[@]}" exec "$name" mkdir -p "/home/tester/agent-bootstrap/$agent"
  "${DOCKER[@]}" cp remote "$name:/home/tester/agent-bootstrap/$agent/"
  "${DOCKER[@]}" cp "agents/$agent" "$name:/home/tester/agent-bootstrap/$agent/"
  "${DOCKER[@]}" cp tests/assert-in-container.sh "$name:/home/tester/assert-in-container.sh"
  "${DOCKER[@]}" exec "$name" bash -c \
    "mkdir -p /home/tester/agent-bootstrap/$agent/$agent/skills/.agent-bootstrap-test-skill && printf '# dummy test skill\n' > /home/tester/agent-bootstrap/$agent/$agent/skills/.agent-bootstrap-test-skill/SKILL.md && chown -R tester:tester /home/tester"

  echo "== [$agent] starting tester user manager (bus for systemctl --user)"
  "${DOCKER[@]}" exec "$name" systemctl start "user@tester.service" || true

  run_bootstrap() {
    local action="$1"
    "${DOCKER[@]}" exec -e AGENT_NAME="$agent" -e SERVER_NAME="$host" -e REMOTE_USER="tester" \
      -e MODEL_PROVIDER="$provider" -e MODEL_NAME="$model" \
      -e ANTHROPIC_API_KEY="dummy-test-key" -e AGENT_ACTION="$action" \
      -e USE_SSL="${USE_SSL:-0}" -e SSL_DAYS="825" \
      "$name" runuser -u tester -- bash "/home/tester/agent-bootstrap/$agent/remote/bootstrap.sh"
  }

  echo "== [$agent] first deploy as no-sudo user (generates sudo script;"
  echo "   may fail on a fresh container until prerequisites exist)"
  run_bootstrap auto || echo "== [$agent] first pass failed as expected pre-prerequisites; continuing"

  echo "== [$agent] generated sudo script as root"
  "${DOCKER[@]}" exec "$name" bash "/home/tester/agent-bootstrap-$agent-sudo.sh"

  echo "== [$agent] second deploy as no-sudo user (must succeed)"
  run_bootstrap auto

  echo "== [$agent] assertions (run 1)"
  "${DOCKER[@]}" exec -e USE_SSL="${USE_SSL:-0}" "$name" runuser -u tester -- bash /home/tester/assert-in-container.sh "$agent"
  echo "== [$agent] nginx -t as root"
  "${DOCKER[@]}" exec "$name" nginx -t

  echo "== [$agent] idempotency (second deploy + sudo run)"
  run_bootstrap auto
  "${DOCKER[@]}" exec "$name" bash "/home/tester/agent-bootstrap-$agent-sudo.sh"
  "${DOCKER[@]}" exec -e USE_SSL="${USE_SSL:-0}" "$name" runuser -u tester -- bash /home/tester/assert-in-container.sh "$agent"

  echo "== [$agent] update path"
  run_bootstrap update
  "${DOCKER[@]}" exec -e USE_SSL="${USE_SSL:-0}" "$name" runuser -u tester -- bash /home/tester/assert-in-container.sh "$agent"

  echo "== [$agent] reboot check (container restart, no login)"
  "${DOCKER[@]}" restart "$name" >/dev/null
  for _ in $(seq 1 30); do
    if "${DOCKER[@]}" exec "$name" systemctl is-system-running >/dev/null 2>&1; then
      break
    fi
    sleep 2
  done
  sleep 5
  "${DOCKER[@]}" exec -e USE_SSL="${USE_SSL:-0}" "$name" runuser -u tester -- bash /home/tester/assert-in-container.sh "$agent"

  echo "== [$agent] PASS"
  "${DOCKER[@]}" rm -f "$name" >/dev/null 2>&1 || true
  trap - EXIT
}

if [ "$AGENT" = all ]; then
  for a in hermes openclaw openhands; do
    run_agent "$a"
  done
else
  run_agent "$AGENT"
fi
echo "ALL DONE"
