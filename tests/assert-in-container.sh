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

_uid="$(id -u)"
if [ -z "${XDG_RUNTIME_DIR:-}" ] && [ -d "/run/user/$_uid" ]; then
  XDG_RUNTIME_DIR="/run/user/$_uid"
  export XDG_RUNTIME_DIR
  export DBUS_SESSION_BUS_ADDRESS="unix:path=$XDG_RUNTIME_DIR/bus"
fi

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
# nginx -t needs root; the harness runs it as root after this script.
# shellcheck disable=SC2329 # invoked indirectly via check
port80() {
  # The service may need a few seconds after is-active before it listens.
  local code="" tries=0
  while [ "$tries" -lt 15 ]; do
    code="$(curl -s -o /tmp/port80-body.txt -w '%{http_code}' --max-time 5 -H "Host: $HOSTNAME_LAN" http://127.0.0.1/ 2>/tmp/port80-err.txt)"
    case "$code" in 2*|3*|401|403) break ;; *) code="" ;; esac
    tries=$((tries + 1))
    sleep 2
  done
  printf 'port80 final_code=%s err=%s body=%s\n' "${code:-none}" "$(cat /tmp/port80-err.txt 2>/dev/null)" "$(head -c 200 /tmp/port80-body.txt 2>/dev/null)" > /tmp/port80-result.txt
  [ -n "$code" ]
}
check "port 80 answers for $HOSTNAME_LAN" port80
cat /tmp/port80-result.txt 2>/dev/null || true
if [ "${USE_SSL:-0}" = "1" ]; then
  # shellcheck disable=SC2329 # invoked indirectly via check
  sslcheck() {
    # Retry: the upstream service needs a few seconds after is-active.
    local code="" tries=0
    while [ "$tries" -lt 15 ]; do
      code="$(curl -sk -o /tmp/ssl-body.txt -w '%{http_code}' --max-time 5 -H "Host: $HOSTNAME_LAN" https://127.0.0.1/ 2>/dev/null)"
      case "$code" in 2*|3*|401|403) break ;; *) code="" ;; esac
      tries=$((tries + 1))
      sleep 2
    done
    printf 'ssl443 final_code=%s\n' "${code:-none}" > /tmp/ssl-result.txt
    [ -n "$code" ]
  }
  check "https 443 answers for $HOSTNAME_LAN" sslcheck
  cat /tmp/ssl-result.txt 2>/dev/null || true
  check "http redirects to https" test "$(curl -s -o /dev/null -w '%{http_code}' -H "Host: $HOSTNAME_LAN" http://127.0.0.1/)" = "301"
fi
check "linger enabled" \
  loginctl show-user "$(id -un)" --property=Linger --value

exit "$fail"
