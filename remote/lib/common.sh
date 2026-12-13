#!/usr/bin/env bash
# Shared helpers for remote (server-side) scripts. Sourced, never executed.
# Runs as the unprivileged SSH user everywhere on the server. No sudo here:
# privileged steps belong to the generated sudo script (phase 4).

log() {
  printf '[%s] %s\n' "${AGENT_NAME:-agent-bootstrap}" "$*"
}

warn() {
  printf '[%s] WARNING: %s\n' "${AGENT_NAME:-agent-bootstrap}" "$*" >&2
}

die() {
  printf '[%s] ERROR: %s\n' "${AGENT_NAME:-agent-bootstrap}" "$*" >&2
  exit 1
}

require_var() {
  local name="$1"
  if [ -z "${!name:-}" ]; then
    die "required environment variable $name is not set"
  fi
}

# Escape a value for use as a sed replacement with | delimiter.
sed_escape() {
  printf '%s' "$1" | sed -e 's/[&|\]/\\&/g'
}

# Render a template file: replaces {{TOKEN}} with the environment value
# of the same name. Usage: render_template SRC DST
render_template() {
  local src="$1" dst="$2" token value
  [ -f "$src" ] || die "template not found: $src"
  mkdir -p "$(dirname "$dst")"
  local tmp
  tmp="$(mktemp)"
  cp "$src" "$tmp"
  for token in AGENT_NAME SERVICE_NAME SERVER_NAME AGENT_PORT MODEL_PROVIDER \
               MODEL_NAME INSTALL_DIR BINARY_PATH SERVICE_CMD REMOTE_USER \
               DEPLOY_HOME STAGED_DIR CONFIG_DIR SKILLS_DIR FRONTEND_DIR USE_SSL SSL_DAYS; do
    value="$(sed_escape "${!token:-}")"
    sed -i "s|{{$token}}|$value|g" "$tmp"
  done
  if grep -q '{{' "$tmp"; then
    warn "unrendered {{TOKEN}} left in $dst:"
    grep '{{' "$tmp" >&2 || true
  fi
  mv "$tmp" "$dst"
}

# Copy a deployed folder's files (except README.md) into a server dir.
# Copy-only: server-only files are never deleted. Usage:
# deploy_tree SRC_DIR DST_DIR LABEL
deploy_tree() {
  local src="$1" dst="$2" label="$3"
  if [ -z "$dst" ]; then
    log "$label: no server target configured, skipping"
    return 0
  fi
  if [ ! -d "$src" ]; then
    log "$label: no folder staged ($src), skipping"
    return 0
  fi
  mkdir -p "$dst"
  local count=0 f
  while IFS= read -r -d '' f; do
    case "$(basename "$f")" in
      README.md) continue ;;
    esac
    mkdir -p "$dst/$(dirname "${f#"$src"/}")"
    cp "$f" "$dst/${f#"$src"/}"
    count=$((count + 1))
  done < <(find "$src" -type f -print0)
  log "$label: copied $count file(s) to $dst"
}

# Write KEY=value lines for the named variables that are set in the
# environment into DST (mode 600). Variables not set are skipped, except
# names listed in REQUIRED_SECRET_VARS which abort when missing.
# Usage: write_env_file DST VAR...
write_env_file() {
  local dst="$1"; shift
  mkdir -p "$(dirname "$dst")"
  local tmp
  tmp="$(mktemp)"
  chmod 600 "$tmp"
  local name
  for name in "$@"; do
    if [ -n "${!name:-}" ]; then
      # Values are written raw; keep one VAR=value per line, no quoting
      # games: generated secrets must not contain newlines.
      case "${!name}" in
        *$'\n'*) die "secret $name contains a newline; refusing to write env file" ;;
      esac
      printf '%s=%s\n' "$name" "${!name}" >> "$tmp"
    else
      case " ${REQUIRED_SECRET_VARS:-} " in
        *" $name "*) rm -f "$tmp"; die "required secret variable $name is not set" ;;
        *) ;; # optional secret not set: skip silently (many provider keys exist)
      esac
    fi
  done
  mv "$tmp" "$dst"
  chmod 600 "$dst"
}

# Set or replace one KEY=value line in an env-style file. Usage:
# env_set FILE KEY VALUE
env_set() {
  local file="$1" key="$2" value="$3"
  mkdir -p "$(dirname "$file")"
  touch "$file"
  chmod 600 "$file"
  if grep -q "^${key}=" "$file"; then
    local tmp
    tmp="$(mktemp)"
    grep -v "^${key}=" "$file" > "$tmp" || true
    mv "$tmp" "$file"
  fi
  printf '%s=%s\n' "$key" "$value" >> "$file"
  chmod 600 "$file"
}

# Like deploy_tree, but *.tpl files are rendered ({{TOKEN}} from env) to
# the target name without the .tpl suffix; plain files are copied raw.
deploy_config_tree() {
  local src="$1" dst="$2"
  if [ -z "$dst" ]; then
    log "config: no server target configured, skipping"
    return 0
  fi
  if [ ! -d "$src" ]; then
    log "config: no folder staged ($src), skipping"
    return 0
  fi
  mkdir -p "$dst"
  local count=0 f rel
  while IFS= read -r -d '' f; do
    case "$(basename "$f")" in
      README.md) continue ;;
    esac
    rel="${f#"$src"/}"
    case "$rel" in
      *.seed.tpl)
        # Seed-only: render only when the target does not exist yet, so an
        # operator-managed config on the server is never clobbered.
        if [ -e "$dst/${rel%.seed.tpl}" ]; then
          log "config: keeping existing $dst/${rel%.seed.tpl} (seed template skipped)"
        else
          render_template "$f" "$dst/${rel%.seed.tpl}"
        fi
        count=$((count + 1)); continue
        ;;
      *.tpl)
        render_template "$f" "$dst/${rel%.tpl}"
        ;;
      *)
        mkdir -p "$dst/$(dirname "$rel")"
        cp "$f" "$dst/$rel"
        ;;
    esac
    count=$((count + 1))
  done < <(find "$src" -type f -print0)
  log "config: deployed $count file(s) to $dst"
}

# Point systemctl --user at the user's session bus when the invoking
# context (ssh exec, docker exec, cron) did not set the session env.
setup_user_bus() {
  local uid_dir
  uid_dir="/run/user/$(id -u)"
  if [ -z "${XDG_RUNTIME_DIR:-}" ] && [ -d "$uid_dir" ]; then
    export XDG_RUNTIME_DIR="$uid_dir"
  fi
  if [ -z "${DBUS_SESSION_BUS_ADDRESS:-}" ] && [ -n "${XDG_RUNTIME_DIR:-}" ] && [ -S "$XDG_RUNTIME_DIR/bus" ]; then
    export DBUS_SESSION_BUS_ADDRESS="unix:path=$XDG_RUNTIME_DIR/bus"
  fi
}

agent_binary_ready() {
  [ -n "${BINARY_PATH:-}" ] && [ -x "$BINARY_PATH" ]
}
