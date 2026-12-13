#!/usr/bin/env bash
# Hermes native install/update. Sourced by remote/bootstrap.sh.
# Verified facts: TODO.md phase 0.
# shellcheck disable=SC2034 # contract variables consumed by remote/bootstrap.sh Runs as the SSH user, never sudo.

INSTALL_DIR="${INSTALL_DIR:-$HOME/.hermes/hermes-agent}"
HERMES_HOME="${HERMES_HOME:-$HOME/.hermes}"
BINARY_PATH="${BINARY_PATH:-$INSTALL_DIR/.hermes/bin/hermes}"
CONFIG_DIR="${CONFIG_DIR:-$HERMES_HOME}"
SKILLS_DIR="${SKILLS_DIR:-$HERMES_HOME/skills}"
FRONTEND_DIR=""
SERVICE_NAME="${SERVICE_NAME:-hermes}"
AGENT_PORT="${AGENT_PORT:-9119}"
AGENT_CHANNEL="${AGENT_CHANNEL:-stable}"
SECRET_ENV_VARS="ANTHROPIC_API_KEY OPENAI_API_KEY OPENROUTER_API_KEY NOUS_API_KEY GOOGLE_API_KEY GEMINI_API_KEY GLM_API_KEY KIMI_API_KEY MINIMAX_API_KEY MINIMAX_CN_API_KEY NVIDIA_API_KEY XIAOMI_API_KEY ARCEEAI_API_KEY OLLAMA_API_KEY DEEPINFRA_API_KEY KILOCODE_API_KEY AI_GATEWAY_API_KEY"
REQUIRED_SECRET_VARS=""
EXTRA_ENV_VARS=""

agent_install() {
  local tmp
  tmp="$(mktemp)"
  log "downloading Hermes installer"
  curl -fsSL https://hermes-agent.nousresearch.com/install.sh -o "$tmp"
  log "running Hermes installer (channel: $AGENT_CHANNEL, no gateway service: we render our own unit)"
  bash "$tmp" --non-interactive --skip-browser --skip-computer-use \
    --no-gateway-service --channel "$AGENT_CHANNEL"
  rm -f "$tmp"
  agent_binary_ready || die "hermes binary not found at $BINARY_PATH after install"
}

agent_update() {
  agent_binary_ready || die "hermes binary missing at $BINARY_PATH; run install first"
  log "updating Hermes (hermes update)"
  "$BINARY_PATH" update
}

agent_configure_model() {
  require_var MODEL_PROVIDER
  require_var MODEL_NAME
  log "configuring Hermes model: provider=$MODEL_PROVIDER model=$MODEL_NAME"
  mkdir -p "$CONFIG_DIR"
  # config.yaml is deployed from agents/hermes/config/ by bootstrap before
  # this step (rendered). Ensure the two model keys match the environment
  # even when an older config.yaml already existed on the server.
  local cfg="$CONFIG_DIR/config.yaml"
  if [ ! -f "$cfg" ]; then
    die "expected rendered $cfg from config/ deployment"
  fi
  if grep -qE '^[[:space:]]*provider:' "$cfg"; then
    sed -i -E "s|^([[:space:]]*provider:).*|\1 \"$MODEL_PROVIDER\"|" "$cfg"
  else
    printf 'model:\n  provider: "%s"\n' "$MODEL_PROVIDER" >> "$cfg"
  fi
  if grep -qE '^[[:space:]]*default:' "$cfg"; then
    local esc
    esc="$(sed_escape "$MODEL_NAME")"
    sed -i -E "s|^([[:space:]]*default:).*|\1 \"$esc\"|" "$cfg"
  fi
  local any_key=0 v
  for v in $SECRET_ENV_VARS; do [ -n "${!v:-}" ] && any_key=1; done
  [ "$any_key" -eq 1 ] || die "no provider API key set for Hermes (expected one of: $SECRET_ENV_VARS)"
  # Provider keys live in ~/.hermes/.env (Hermes convention, mode 600).
  local var
  for var in $SECRET_ENV_VARS; do
    if [ -n "${!var:-}" ]; then
      env_set "$CONFIG_DIR/.env" "$var" "${!var}"
    fi
  done
  log "Hermes model configured in $cfg"
}

agent_service_cmd() {
  # Foreground gateway; the web dashboard/serve listener is confirmed
  # against the installed binary in the Docker tests (phase 7). The
  # dashboard port is the documented default (9119).
  printf '%s dashboard --host 127.0.0.1 --port %s' "$BINARY_PATH" "$AGENT_PORT"
}
