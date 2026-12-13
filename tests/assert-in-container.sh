#!/usr/bin/env bash
# Runs INSIDE the test container as the no-sudo user (tester).
# Usage: assert-in-container.sh <agent>
set -u

AGENT="${1:?agent required}"
case "$AGENT" in
  hermes)   HOSTNAME_LAN="hermes.lan";   BINARY="$HOME/.hermes/hermes-agent/.hermes/bin/hermes" ;;
  openclaw) HOSTNAME_LAN="openclaw.lan"; BINARY="$HOME/.npm-global/bin/openclaw" ;;
  openhands) HOSTNAME_LAN="openhands.lan"; BINARY="$HOME/.local/bin/openhands" ;;
  *) echo "unknown agent: $AGENT" >&2; exit 2 ;;
esac

fail=0
check() {
  local label="$1"; shift
  if "$@" >/dev/null 2>&1; then
    echo "PASS $label"
  else
    echo "FAIL $label"
    fail=1
  fi
}

check "binary exists: $BINARY" test -x "$BINARY"
check "user unit file" test -f "$HOME/.config/systemd/user/$AGENT.service"
check "service enabled" systemctl --user is-enabled "$AGENT"
check "service active" systemctl --user is-active "$AGENT"
check "secrets env mode 600" test "$(stat -c %a "$HOME/.config/$AGENT/$AGENT.env")" = "600"
check "secrets env has dummy key" grep -q "dummy-test-key" "$HOME/.config/$AGENT/$AGENT.env"
# shellcheck disable=SC2329 # invoked indirectly via check
skill_marker() {
  find "$HOME/.hermes/skills" "$HOME/.openclaw/workspace/skills" \
       "$HOME/.openhands/skills" -name SKILL.md 2>/dev/null | grep -q .
}
check "skill marker deployed" skill_marker
check "sudo script executable" test -x "$HOME/agent-bootstrap-$AGENT-sudo.sh"
check "nginx site installed" test -f "/etc/nginx/sites-enabled/agent-bootstrap-$AGENT.conf"
check "nginx config valid" nginx -t
check "port 80 answers for $HOSTNAME_LAN" \
  curl -fsS -H "Host: $HOSTNAME_LAN" http://127.0.0.1/ -o /dev/null
check "linger enabled" \
  loginctl show-user "$(id -un)" --property=Linger --value

exit "$fail"
