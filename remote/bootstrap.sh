#!/usr/bin/env bash
# Remote entry point: runs ON the server as the unprivileged SSH user.
# Uploaded and executed by bin/deploy.sh over SSH. Never calls sudo:
# privileged steps are generated into ~/agent-bootstrap-<agent>-sudo.sh
# for the operator to review and run with sudo.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
STAGED_DIR="$(dirname "$SCRIPT_DIR")"
export STAGED_DIR

# shellcheck source=remote/lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"

require_var AGENT_NAME
case "$AGENT_NAME" in
  hermes|openclaw|openhands) ;;
  *) die "unknown agent: $AGENT_NAME" ;;
esac

AGENT_DIR="$STAGED_DIR/$AGENT_NAME"
[ -f "$AGENT_DIR/install.sh" ] || die "staged agent files missing: $AGENT_DIR/install.sh"
# shellcheck source=agents/hermes/install.sh
source "$AGENT_DIR/install.sh"

SERVER_NAME="${SERVER_NAME:-$AGENT_NAME.lan}"
AGENT_ACTION="${AGENT_ACTION:-auto}"
START_SERVICE="${START_SERVICE:-1}"
SUDO_SCRIPT_NAME="${SUDO_SCRIPT_NAME:-agent-bootstrap-$AGENT_NAME-sudo.sh}"
export SERVER_NAME SERVICE_NAME AGENT_PORT

case "$AGENT_PORT" in
  ''|*[!0-9]*) die "AGENT_PORT must be numeric, got: ${AGENT_PORT:-<empty>}" ;;
esac

export PATH="$HOME/.local/bin:$HOME/.npm-global/bin:$PATH"
export DEPLOY_HOME="$HOME"

log "agent=$AGENT_NAME server=$SERVER_NAME port=$AGENT_PORT action=$AGENT_ACTION user=$(id -un)"

# --- install or update ---------------------------------------------------
action="$AGENT_ACTION"
if [ "$action" = auto ]; then
  if agent_binary_ready; then
    action=update
  else
    action=install
  fi
fi
case "$action" in
  install) log "installing $AGENT_NAME"; agent_install ;;
  update)
    agent_binary_ready || die "action=update but $AGENT_NAME binary missing at ${BINARY_PATH:-?}; run install first"
    log "updating $AGENT_NAME"; agent_update ;;
  *) die "unknown AGENT_ACTION: $AGENT_ACTION (expected auto|install|update)" ;;
esac

# --- config, model/providers, skills, front end ---------------------------
deploy_config_tree "$AGENT_DIR/config" "$CONFIG_DIR"
agent_configure_model
deploy_tree "$AGENT_DIR/skills" "$SKILLS_DIR" "skills"
if [ -n "${FRONTEND_DIR:-}" ]; then
  deploy_tree "$AGENT_DIR/front_end" "$FRONTEND_DIR" "front_end"
else
  log "front_end: built-in UI for $AGENT_NAME, nothing to deploy"
fi

# --- secrets env file (mode 600, user-owned) ------------------------------
ENV_DIR="$HOME/.config/$AGENT_NAME"
read -r -a _secret_vars <<< "${SECRET_ENV_VARS:-}"
read -r -a _extra_vars <<< "${EXTRA_ENV_VARS:-}"
write_env_file "$ENV_DIR/$AGENT_NAME.env" "${_secret_vars[@]}" "${_extra_vars[@]}"
log "secrets env file written: $ENV_DIR/$AGENT_NAME.env (mode 600)"

# --- systemd --user unit ---------------------------------------------------
SERVICE_CMD="$(agent_service_cmd)"
export SERVICE_CMD
UNIT_DIR="$HOME/.config/systemd/user"
render_template "$SCRIPT_DIR/systemd/agent.service.tpl" "$UNIT_DIR/$SERVICE_NAME.service"
log "user unit installed: $UNIT_DIR/$SERVICE_NAME.service"
log "ExecStart: $SERVICE_CMD"

if [ "$START_SERVICE" = 1 ]; then
  systemctl --user daemon-reload
  systemctl --user enable --now "$SERVICE_NAME"
  if systemctl --user is-active --quiet "$SERVICE_NAME"; then
    log "service active: systemctl --user status $SERVICE_NAME"
  else
    warn "service not active yet; check: journalctl --user -u $SERVICE_NAME"
    warn "if the user bus is unavailable without a login, enable linger (sudo script) and retry:"
    warn "  systemctl --user daemon-reload && systemctl --user enable --now $SERVICE_NAME"
    die "service failed to start"
  fi
else
  log "START_SERVICE=0: unit installed and enabled file written, not started here"
  systemctl --user enable "$SERVICE_NAME" 2>/dev/null \
    || log "could not enable here (no user bus?); linger + first login will pick it up after: systemctl --user enable --now $SERVICE_NAME"
fi

# --- staged Nginx site + generated sudo script -----------------------------
render_template "$SCRIPT_DIR/nginx/agent.conf.tpl" "$STAGED_DIR/nginx/$AGENT_NAME.conf"
log "Nginx site staged: $STAGED_DIR/nginx/$AGENT_NAME.conf"

SUDO_SCRIPT_PATH="$HOME/$SUDO_SCRIPT_NAME"
render_template "$SCRIPT_DIR/sudo/sudo.sh.tpl" "$SUDO_SCRIPT_PATH"
chmod +x "$SUDO_SCRIPT_PATH"
log "generated sudo script: $SUDO_SCRIPT_PATH"

cat <<EOF

==> $AGENT_NAME $action complete (user-level setup)
Privileged setup still pending. Review and run as root:
  sudo $SUDO_SCRIPT_PATH
That script does: apt update/upgrade, prerequisites (Node 24, uv),
Docker install + docker group, linger for $(id -un), Nginx site for $SERVER_NAME.
Service:  systemctl --user status $SERVICE_NAME
Logs:     journalctl --user -u $SERVICE_NAME
URL after sudo script: http://$SERVER_NAME/  (Nginx :80 -> 127.0.0.1:$AGENT_PORT)
EOF
