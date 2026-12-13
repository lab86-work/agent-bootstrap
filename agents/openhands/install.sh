#!/usr/bin/env bash
# OpenHands native install/update. Sourced by remote/bootstrap.sh.
# Verified facts: TODO.md phase 0.
# shellcheck disable=SC2034 # contract variables consumed by remote/bootstrap.sh The agent process runs natively
# (`openhands web`); Docker on the server is only its runtime.
# Not used: standalone binary (its `web` command is broken when packaged)
# and `openhands serve` (runs the GUI server in Docker).

OPENHANDS_HOME="${OPENHANDS_HOME:-$HOME/.openhands}"
INSTALL_DIR="${INSTALL_DIR:-$HOME/.local/share/uv/tools/openhands}"
BINARY_PATH="${BINARY_PATH:-$HOME/.local/bin/openhands}"
CONFIG_DIR="${CONFIG_DIR:-$OPENHANDS_HOME}"
SKILLS_DIR="${SKILLS_DIR:-$OPENHANDS_HOME/skills}"
FRONTEND_DIR=""
SERVICE_NAME="${SERVICE_NAME:-openhands}"
AGENT_PORT="${AGENT_PORT:-12000}"
SECRET_ENV_VARS="FORGEJO_TOKEN PENNYROUTER_API_KEY ANTHROPIC_API_KEY OPENAI_API_KEY OPENROUTER_API_KEY"
REQUIRED_SECRET_VARS=""
EXTRA_ENV_VARS="LLM_MODEL LLM_API_KEY LLM_BASE_URL"

ensure_uv() {
  export PATH="$HOME/.local/bin:/usr/local/bin:$PATH"
  if command -v uv >/dev/null 2>&1; then
    return 0
  fi
  log "installing uv for the deploy user"
  curl -LsSf https://astral.sh/uv/install.sh | sh
  export PATH="$HOME/.local/bin:$PATH"
  command -v uv >/dev/null 2>&1 || die "uv install failed; not on PATH after install"
}

agent_install() {
  ensure_uv
  # --with authlib: the current openhands package imports authlib but does
  # not declare it; without it `openhands web` dies with ModuleNotFoundError
  # (observed in Docker tests, journal: openhands/sdk/llm/auth/openai.py).
  log "installing OpenHands via uv tool (python 3.12, --with authlib)"
  uv tool install openhands --with authlib --python 3.12
  agent_binary_ready || die "openhands binary not found at $BINARY_PATH after install"
}

agent_update() {
  ensure_uv
  agent_binary_ready || die "openhands binary missing at $BINARY_PATH; run install first"
  log "updating OpenHands (uv tool reinstall latest, --with authlib)"
  uv tool upgrade openhands || true
  uv tool install --force openhands --with authlib --python 3.12
}

agent_configure_model() {
  require_var MODEL_PROVIDER
  require_var MODEL_NAME
  log "configuring OpenHands model via env: provider=$MODEL_PROVIDER model=$MODEL_NAME"
  # LLM_* variables are exported into the service env file by bootstrap
  # through EXTRA_ENV_VARS yielded here: LLM_MODEL / LLM_API_KEY come from
  # agent_model_env(), evaluated by activate_model_env below.
  agent_model_env
}

# Sets LLM_MODEL / LLM_API_KEY / LLM_BASE_URL in the current environment
# from MODEL_PROVIDER / MODEL_NAME and the provider secret variables.
agent_model_env() {
  # Default: MODEL_PROVIDER=custom against MODEL_BASE_URL
  # (http://gateway.srv.lan/v1). LiteLLM speaks openai/* to such gateways,
  # so the model becomes openai/<MODEL_NAME> (e.g. openai/openrouter/pair/low).
  case "$MODEL_PROVIDER" in
    custom)
      LLM_API_KEY="${PENNYROUTER_API_KEY:-${OPENAI_API_KEY:-}}"
      case "$MODEL_NAME" in
        openai/*) LLM_MODEL="$MODEL_NAME" ;;
        *) LLM_MODEL="openai/$MODEL_NAME" ;;
      esac
      ;;
    anthropic) LLM_API_KEY="${ANTHROPIC_API_KEY:-}" ;;
    openai)    LLM_API_KEY="${OPENAI_API_KEY:-}" ;;
    openrouter) LLM_API_KEY="${OPENROUTER_API_KEY:-}" ;;
    *) warn "unknown MODEL_PROVIDER '$MODEL_PROVIDER'; LLM_API_KEY left unset" ;;
  esac
  if [ "$MODEL_PROVIDER" != "custom" ] && [ "$MODEL_PROVIDER" != "pennyrouter" ]; then
    case "$MODEL_NAME" in
      */*) LLM_MODEL="$MODEL_NAME" ;;
      *) LLM_MODEL="$MODEL_PROVIDER/$MODEL_NAME" ;;
    esac
  fi
  if [ -z "${LLM_BASE_URL:-}" ] && [ -n "${MODEL_BASE_URL:-}" ]; then
    LLM_BASE_URL="$MODEL_BASE_URL"
  fi
  export LLM_MODEL LLM_API_KEY
  if [ -n "${LLM_BASE_URL:-}" ]; then
    export LLM_BASE_URL
  fi
  [ -n "${LLM_API_KEY:-}" ] || die "no API key for provider '$MODEL_PROVIDER' (looked in PENNYROUTER_API_KEY / ANTHROPIC_API_KEY / OPENAI_API_KEY / OPENROUTER_API_KEY)"
}

agent_service_cmd() {
  printf '%s --override-with-envs web --host 127.0.0.1 --port %s' "$BINARY_PATH" "$AGENT_PORT"
}
