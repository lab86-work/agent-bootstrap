#!/usr/bin/env bash
# OpenClaw native install/update. Sourced by remote/bootstrap.sh.
# Verified facts: TODO.md phase 0.
# shellcheck disable=SC2034 # contract variables consumed by remote/bootstrap.sh Runs as the SSH user, never sudo.
# Prerequisite: Node >=24.16 <25 or >=26.1 installed by the generated
# sudo script — the official installer would otherwise sudo-install Node.

OPENCLAW_HOME="${OPENCLAW_HOME:-$HOME/.openclaw}"
INSTALL_DIR="${INSTALL_DIR:-$HOME/.npm-global/lib/node_modules/openclaw}"
BINARY_PATH="${BINARY_PATH:-$HOME/.npm-global/bin/openclaw}"
CONFIG_DIR="${CONFIG_DIR:-$OPENCLAW_HOME}"
SKILLS_DIR="${SKILLS_DIR:-$OPENCLAW_HOME/workspace/skills}"
FRONTEND_DIR=""
SERVICE_NAME="${SERVICE_NAME:-openclaw}"
AGENT_PORT="${AGENT_PORT:-18789}"
AGENT_VERSION="${AGENT_VERSION:-}"
SECRET_ENV_VARS="FORGEJO_TOKEN PENNYROUTER_API_KEY ANTHROPIC_API_KEY OPENAI_API_KEY OPENROUTER_API_KEY GOOGLE_API_KEY GEMINI_API_KEY"
REQUIRED_SECRET_VARS=""
EXTRA_ENV_VARS=""

agent_install() {
  # The installer configures npm's user prefix (~/.npm-global) itself when
  # the global prefix is not writable; it must never need sudo here.
  command -v node >/dev/null 2>&1 || die "node not found; run the generated sudo script first (installs Node 24)"
  local tmp
  tmp="$(mktemp)"
  log "downloading OpenClaw installer"
  curl -fsSL https://openclaw.ai/install.sh -o "$tmp"
  local args=(--install-method npm --no-onboard --no-prompt)
  if [ -n "$AGENT_VERSION" ]; then
    args+=(--version "$AGENT_VERSION")
  fi
  log "running OpenClaw installer (npm, no onboard: we render our own unit)"
  OPENCLAW_NO_PROMPT=1 bash "$tmp" "${args[@]}"
  rm -f "$tmp"
  export PATH="$HOME/.npm-global/bin:$PATH"
  agent_binary_ready || die "openclaw binary not found at $BINARY_PATH after install"
}

agent_update() {
  export PATH="$HOME/.npm-global/bin:$PATH"
  agent_binary_ready || die "openclaw binary missing at $BINARY_PATH; run install first"
  log "updating OpenClaw (openclaw update)"
  "$BINARY_PATH" update </dev/null || {
    log "openclaw update failed; falling back to npm i -g openclaw@latest"
    npm install -g openclaw@latest
  }
}

agent_configure_model() {
  require_var MODEL_PROVIDER
  require_var MODEL_NAME
  mkdir -p "$OPENCLAW_HOME/workspace/skills" "$OPENCLAW_HOME/workspace/.agents/skills"
  # Resolve the provider id: existing servers use "pennyrouter" for the
  # custom gateway (http://gateway.srv.lan/v1); fresh installs use "custom".
  local provider_id="pennyrouter"
  if [ -f "$CONFIG_DIR/openclaw.json" ]; then
    if grep -q '"pennyrouter"' "$CONFIG_DIR/openclaw.json"; then
      provider_id="pennyrouter"
    elif grep -q '"custom"' "$CONFIG_DIR/openclaw.json"; then
      provider_id="custom"
    else
      provider_id="$MODEL_PROVIDER"
    fi
  fi
  local ref
  case "$MODEL_NAME" in
    "$provider_id/"*) ref="$MODEL_NAME" ;;
    *) ref="$provider_id/$MODEL_NAME" ;;
  esac
  log "configuring OpenClaw model: ref=$ref port=$AGENT_PORT"
  export PATH="$HOME/.npm-global/bin:$PATH"
  local cfg="$CONFIG_DIR/openclaw.json"
  # Seed a minimal config on first deploy. gateway.mode=local is required:
  # without it the gateway refuses to start ("existing config is missing
  # gateway.mode"). Later runs preserve the operator's existing config.
  if [ ! -f "$cfg" ]; then
    mkdir -p "$CONFIG_DIR"
    cat > "$cfg" <<EOF
{
  "gateway": { "mode": "local", "port": $AGENT_PORT, "trustedProxies": ["127.0.0.1"] },
  "agents": { "defaults": { "model": "$ref" } },
  "models": { "providers": { "pennyrouter": { "baseUrl": "${MODEL_BASE_URL:-http://gateway.srv.lan/v1}", "api": "openai-completions", "models": [{ "id": "$MODEL_NAME", "name": "$MODEL_NAME" }] } } }
}
EOF
    log "seeded minimal OpenClaw config: $cfg"
  fi
  # Apply port/mode via the CLI when available (idempotent). Each set is
  # independent: a failure warns instead of aborting the deploy.
  "$BINARY_PATH" config set gateway.port "$AGENT_PORT" </dev/null >/dev/null 2>&1     || warn "could not 'openclaw config set gateway.port' (config seeded manually)"
  "$BINARY_PATH" config set gateway.mode local </dev/null >/dev/null 2>&1     || warn "could not 'openclaw config set gateway.mode local'"
  # The model ref is validated against the provider catalog: an unknown
  # model (e.g. a dummy test value) is rejected here. The gateway still
  # serves its UI with the runtime default model in that case.
  if [ -n "${MODEL_BASE_URL:-}" ]; then
    "$BINARY_PATH" config set "models.providers.$provider_id.baseUrl" "$MODEL_BASE_URL" </dev/null >/dev/null 2>&1 \
      || warn "could not set models.providers.$provider_id.baseUrl"
  fi
  if [ -n "${PENNYROUTER_API_KEY:-}" ]; then
    "$BINARY_PATH" config set "models.providers.$provider_id.apiKey" "$PENNYROUTER_API_KEY" </dev/null >/dev/null 2>&1 \
      || warn "could not set models.providers.$provider_id.apiKey from PENNYROUTER_API_KEY"
    log "wrote PENNYROUTER_API_KEY into openclaw config (value not printed)"
  fi
  local model_out
  model_out="$("$BINARY_PATH" config set agents.defaults.model "$ref" </dev/null 2>&1)" || true
  case "$model_out" in
    *"Cannot set"*|*"Unknown model"*)
      warn "model ref '$ref' not applied by config set (unknown to provider catalog?): $model_out"
      warn "gateway will use its runtime default model; set a real MODEL_NAME for production"
      ;;
    *) log "OpenClaw model configured: $ref" ;;
  esac
}

agent_service_cmd() {
  # --bind loopback: Nginx is the only entry point. Without it the gateway
  # defaults to bind=auto in container-like environments and refuses to
  # start without an auth token (observed in Docker tests).
  printf '%s gateway --port %s --bind loopback' "$BINARY_PATH" "$AGENT_PORT"
}
