#!/usr/bin/env bash
# agent-bootstrap controller: runs on the OPERATOR machine.
# SSHes to the target Ubuntu server as a user without sudo, uploads the
# remote scripts + per-agent folders, passes configuration and decrypted
# SOPS secrets as environment variables (never in argv), and runs the
# remote bootstrap. Privileged steps are generated on the server as a
# sudo script for the operator to run manually.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

ACTION="auto"
DRY_RUN=0
CONTINUE_ON_ERROR=0
AGENTS_ARG=""
USER_ARG=""
HOST_ARG=""

usage() {
  cat <<'EOF'
Usage: bin/deploy.sh <hermes|openclaw|openhands|all> [options]

Options:
  --update              update only (fail if the agent is not installed)
  --install             install (forced; installers are idempotent)
  --user <user>         SSH user (default: $REMOTE_USER or current user)
  --host <host>         target host (default: per-agent <agent>_HOST or <agent>.lan)
  --continue-on-error   with "all": keep going after one agent fails
  --dry-run             print the plan, do not connect
  -h, --help            this help

Environment (see config/agents.env.example):
  REMOTE_USER SSH_KEY SSH_OPTS HERMES_HOST OPENCLAW_HOST OPENHANDS_HOST
  MODEL_PROVIDER MODEL_NAME AGENT_PORT AGENT_VERSION AGENT_CHANNEL
  SOPS_AGE_SSH_PRIVATE_KEY_FILE (default: ~/.ssh/id_ed25519)
Secrets:
  SOPS-encrypted files in agents/<agent>/secrets/, file name = env var
  name in capitals. Decrypted locally only; the private SSH key never
  leaves this machine and decryption never happens on the server.
EOF
}

die() { printf 'deploy: ERROR: %s\n' "$*" >&2; exit 1; }
log() { printf 'deploy: %s\n' "$*"; }

while [ $# -gt 0 ]; do
  case "$1" in
    hermes|openclaw|openhands|all) AGENTS_ARG="$1"; shift ;;
    --update) ACTION="update"; shift ;;
    --install|--init) ACTION="install"; shift ;;
    --user) [ $# -ge 2 ] || die "--user needs a value"; USER_ARG="$2"; shift 2 ;;
    --host) [ $# -ge 2 ] || die "--host needs a value"; HOST_ARG="$2"; shift 2 ;;
    --continue-on-error) CONTINUE_ON_ERROR=1; shift ;;
    --dry-run) DRY_RUN=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die "unknown argument: $1 (see --help)" ;;
  esac
done
[ -n "$AGENTS_ARG" ] || { usage >&2; die "missing agent (hermes|openclaw|openhands|all)"; }

# Optional local overrides (git-ignored), then per-agent example defaults.
if [ -f config/agents.env ]; then
  set -a; # shellcheck disable=SC1091
  source config/agents.env; set +a
fi

REMOTE_USER="${USER_ARG:-${REMOTE_USER:-$USER}}"
[ -n "$REMOTE_USER" ] || die "cannot determine SSH user; set REMOTE_USER or pass --user"

ssh_opts=()
if [ -n "${SSH_KEY:-}" ]; then ssh_opts+=( -i "$SSH_KEY" ); fi
if [ -n "${SSH_OPTS:-}" ]; then
  # Intentional word splitting for operator-provided ssh options.
  read -r -a _extra_opts <<< "$SSH_OPTS"
  ssh_opts+=( "${_extra_opts[@]}" )
fi

host_for() {
  local agent="$1"
  if [ -n "$HOST_ARG" ]; then printf '%s' "$HOST_ARG"; return 0; fi
  case "$agent" in
    hermes)   printf '%s' "${HERMES_HOST:-hermes.lan}" ;;
    openclaw) printf '%s' "${OPENCLAW_HOST:-openclaw.lan}" ;;
    openhands) printf '%s' "${OPENHANDS_HOST:-openhands.lan}" ;;
  esac
}

# Decrypt agents/<agent>/secrets/* locally and export each value.
# File name is the env var name (capitals); content is dotenv NAME=value.
load_secrets() {
  local agent="$1" dir="agents/$1/secrets" f var line key val
  [ -d "$dir" ] || return 0
  for f in "$dir"/*; do
    [ -f "$f" ] || continue
    var="$(basename "$f")"
    [ "$var" = "README.md" ] && continue
    case "$var" in *.example) continue ;; esac
    case "$var" in
      *[!A-Z0-9_]*|'') log "skipping secrets file with non-env-var name: $f"; continue ;;
    esac
    command -v sops >/dev/null 2>&1 || die "sops not found but $f exists; install sops on the operator machine"
    export SOPS_AGE_SSH_PRIVATE_KEY_FILE="${SOPS_AGE_SSH_PRIVATE_KEY_FILE:-$HOME/.ssh/id_ed25519}"
    [ -f "$SOPS_AGE_SSH_PRIVATE_KEY_FILE" ] || die "SSH private key for SOPS not found: $SOPS_AGE_SSH_PRIVATE_KEY_FILE (set SOPS_AGE_SSH_PRIVATE_KEY_FILE)"
    line="$(sops decrypt --input-type dotenv --output-type dotenv "$f")" \
      || die "sops decrypt failed for $f"
    key="${line%%=*}"; val="${line#*=}"
    [ "$key" = "$var" ] || die "secret file $f holds $key, expected $var (file name must equal env var name)"
    printf -v "$var" '%s' "$val"
    # Intentional dynamic export: $var holds the env var NAME (from the file name).
    # shellcheck disable=SC2163
    export "$var"
    log "secret loaded: $var"
  done
  return 0
}

deploy_one() {
  local agent="$1"
  local host target staging
  host="$(host_for "$agent")"
  [ -n "$host" ] || die "no host for $agent"
  target="$REMOTE_USER@$host"
  staging="agent-bootstrap/$agent"

  MODEL_PROVIDER="${MODEL_PROVIDER:-pennyrouter}"
  MODEL_NAME="${MODEL_NAME:-openrouter/pair/low}"
  MODEL_BASE_URL="${MODEL_BASE_URL:-http://gateway.srv.lan/v1}"
  export MODEL_PROVIDER MODEL_NAME MODEL_BASE_URL

  load_secrets "$agent"

  if [ "$DRY_RUN" = 1 ]; then
    log "[dry-run] $agent -> $target (action=$ACTION, model=$MODEL_PROVIDER/$MODEL_NAME)"
    log "[dry-run] would upload remote/ + agents/$agent/ to ~/$staging and run remote/bootstrap.sh"
    return 0
  fi

  log "connecting to $target ($agent, action=$ACTION)"
  # shellcheck disable=SC2029 # $staging is our literal remote path, expanded client-side on purpose
  ssh "${ssh_opts[@]}" "$target" "mkdir -p ~/$staging" \
    || die "ssh to $target failed"

  log "uploading remote/ and agents/$agent/ to ~/$staging"
  if command -v rsync >/dev/null 2>&1; then
    rsync -a -e "ssh ${ssh_opts[*]:-}" remote "$target:~/${staging}/" \
      || die "rsync of remote/ failed"
    rsync -a -e "ssh ${ssh_opts[*]:-}" "agents/$agent" "$target:~/${staging}/" \
      || die "rsync of agents/$agent failed"
  else
    scp "${ssh_opts[@]}" -r remote "$target:~/${staging}/" \
      || die "scp of remote/ failed"
    scp "${ssh_opts[@]}" -r "agents/$agent" "$target:~/${staging}/" \
      || die "scp of agents/$agent failed"
  fi

  # Environment (incl. decrypted secrets) travels in a mode-600 file over
  # the SSH session only — never in argv, never in logs, shredded after use.
  local env_tmp env_lines var
  env_tmp="$(mktemp)"
  chmod 600 "$env_tmp"
  {
    printf 'AGENT_NAME=%s\n' "$agent"
    printf 'AGENT_ACTION=%s\n' "$ACTION"
    printf 'SERVER_NAME=%s\n' "$host"
    printf 'REMOTE_USER=%s\n' "$REMOTE_USER"
    printf 'MODEL_PROVIDER=%s\n' "$MODEL_PROVIDER"
    printf 'MODEL_NAME=%s\n' "$MODEL_NAME"
    for var in AGENT_PORT AGENT_VERSION AGENT_CHANNEL LLM_BASE_URL MODEL_BASE_URL \
               START_SERVICE SUDO_SCRIPT_NAME USE_SSL SSL_DAYS FORGEJO_URL; do
      if [ -n "${!var:-}" ]; then
        printf '%s=%q\n' "$var" "${!var}"
      fi
    done
    # Provider/agent secrets decrypted above: pass known secret names.
    for var in ANTHROPIC_API_KEY OPENAI_API_KEY OPENROUTER_API_KEY \
               NOUS_API_KEY GOOGLE_API_KEY GEMINI_API_KEY GLM_API_KEY \
               KIMI_API_KEY MINIMAX_API_KEY MINIMAX_CN_API_KEY \
               NVIDIA_API_KEY XIAOMI_API_KEY ARCEEAI_API_KEY \
               OLLAMA_API_KEY DEEPINFRA_API_KEY KILOCODE_API_KEY \
               AI_GATEWAY_API_KEY PENNYROUTER_API_KEY FORGEJO_TOKEN HERMES_API_KEY OPENCLAW_API_KEY \
               OPENHANDS_API_KEY; do
      if [ -n "${!var:-}" ]; then
        printf '%s=%q\n' "$var" "${!var}"
      fi
    done
  } > "$env_tmp"
  env_lines="$env_tmp"

  log "running remote bootstrap on $target"
  # shellcheck disable=SC2029 # $staging is our literal remote path (client-side expansion intended)
  ssh "${ssh_opts[@]}" "$target" \
    "umask 077; cat > ~/${staging}/remote.env" < "$env_lines" \
    || { rm -f "$env_tmp"; die "uploading remote env file failed"; }
  rm -f "$env_tmp"
  # shellcheck disable=SC2029
  ssh "${ssh_opts[@]}" "$target" \
    "set -a; . ~/${staging}/remote.env; shred -u ~/${staging}/remote.env; set +a; bash ~/${staging}/remote/bootstrap.sh" \
    || die "remote bootstrap failed for $agent on $target (see journalctl --user -u $agent there)"

  log "done: $agent on $target"
  log "next (once, as root on $target): sudo ~/agent-bootstrap-$agent-sudo.sh"
  log "on a fresh server, run this deploy once more afterwards: bin/deploy.sh $agent"
}

case "$AGENTS_ARG" in
  all)
    failed=0
    for a in hermes openclaw openhands; do
      if ! deploy_one "$a"; then
        failed=1
        if [ "$CONTINUE_ON_ERROR" = 1 ]; then
          log "FAILED: $a (continuing)"
        else
          die "agent $a failed; stopping (use --continue-on-error to deploy the rest)"
        fi
      fi
    done
    [ "$failed" = 0 ] || die "one or more agents failed"
    ;;
  *) deploy_one "$AGENTS_ARG" ;;
esac
