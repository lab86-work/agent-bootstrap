#!/usr/bin/env bash
# Encrypt plaintext secret files in agents/<agent>/secrets/ with SOPS,
# to the recipient in the operator's current SSH public key.
#
# Convention (see README "Secrets"): one file per environment variable;
# the file name IS the variable name in capitals (ANTHROPIC_API_KEY,
# PENNYROUTER_API_KEY, FORGEJO_TOKEN, ...). Fill the committed *.example
# placeholders into same-named files without the suffix, then run:
#
#   bin/encrypt-secrets.sh [hermes|openclaw|openhands|all] [--dry-run]
#
# Each plaintext file must contain either "NAME=value" (name must match
# the file name) or a bare single-line value. The script encrypts it in
# place with SOPS (dotenv in/out) and prints the `git add -f` commands:
# plaintext secret files are git-ignored on purpose, so the encrypted
# result needs a force-add to be committed. Values are never printed.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

AGENTS_ARG="all"
DRY_RUN=0
for arg in "$@"; do
  case "$arg" in
    hermes|openclaw|openhands|all) AGENTS_ARG="$arg" ;;
    --dry-run) DRY_RUN=1 ;;
    -h|--help)
      echo "usage: $0 [hermes|openclaw|openhands|all] [--dry-run]"
      echo "encrypts agents/<agent>/secrets/<ENV_VAR_NAME> plaintext files in place (SOPS, SSH-key recipient)"
      exit 0 ;;
    *) echo "encrypt-secrets: unknown argument: $arg" >&2; exit 2 ;;
  esac
done

SSH_PUBKEY_FILE="${SSH_PUBKEY_FILE:-$HOME/.ssh/id_ed25519.pub}"
[ -f "$SSH_PUBKEY_FILE" ] || { echo "encrypt-secrets: SSH public key not found: $SSH_PUBKEY_FILE (set SSH_PUBKEY_FILE)" >&2; exit 1; }
RECIPIENT="$(cat "$SSH_PUBKEY_FILE")"
case "$RECIPIENT" in
  ssh-ed25519\ *) ;;
  *) echo "encrypt-secrets: WARNING: $SSH_PUBKEY_FILE is not ssh-ed25519; SOPS age recipients from SSH keys need ed25519" >&2 ;;
esac
command -v sops >/dev/null 2>&1 || { echo "encrypt-secrets: sops not found; install sops on this machine" >&2; exit 1; }

is_encrypted() {
  grep -qE 'ENC\[|sops_age__|BEGIN AGE ENCRYPTED FILE' "$1"
}

encrypt_one() {
  local agent="$1" file="$2"
  local var value tmp_plain tmp_enc
  var="$(basename "$file")"
  case "$var" in
    *[!A-Z0-9_]*|'') echo "encrypt-secrets: skip $file (file name is not an env var name in capitals)"; return 0 ;;
    README.md|*.example) return 0 ;;
  esac
  [ -f "$file" ] || return 0
  if is_encrypted "$file"; then
    echo "encrypt-secrets: already encrypted, skipping: $file"
    return 0
  fi
  # Read plaintext: dotenv NAME=value or a bare single-line value.
  local first_line
  first_line="$(grep -v '^#' "$file" | grep -v '^$' | head -n 1 || true)"
  if [ -z "$first_line" ]; then
    echo "encrypt-secrets: skip $file (empty; fill in the value first)"
    return 0
  fi
  case "$first_line" in
    *=*)
      [ "${first_line%%=*}" = "$var" ] || { echo "encrypt-secrets: ERROR $file holds ${first_line%%=*} but file name says $var" >&2; return 1; }
      value="${first_line#*=}"
      ;;
    *) value="$first_line" ;;
  esac
  [ -n "$value" ] || { echo "encrypt-secrets: skip $file (empty value; fill it in first)"; return 0; }

  if [ "$DRY_RUN" = 1 ]; then
    echo "encrypt-secrets: [dry-run] would encrypt $file -> $file (var $var)"
    return 0
  fi

  tmp_plain="$(mktemp)"; chmod 600 "$tmp_plain"
  tmp_enc="$(mktemp)"
  printf '%s=%s\n' "$var" "$value" > "$tmp_plain"
  sops encrypt --age "$RECIPIENT" --input-type dotenv --output-type dotenv "$tmp_plain" > "$tmp_enc"
  shred -u "$tmp_plain" 2>/dev/null || rm -f "$tmp_plain"
  mv "$tmp_enc" "$file"
  chmod 644 "$file"
  echo "encrypt-secrets: encrypted $file"
  echo "  commit it with: git add -f $file"
}

case "$AGENTS_ARG" in
  all) agents="hermes openclaw openhands" ;;
  *) agents="$AGENTS_ARG" ;;
esac

for agent in $agents; do
  dir="agents/$agent/secrets"
  [ -d "$dir" ] || continue
  for f in "$dir"/*; do
    [ -f "$f" ] || continue
    encrypt_one "$agent" "$f"
  done
done
echo "encrypt-secrets: done (decrypt locally with: SOPS_AGE_SSH_PRIVATE_KEY_FILE=\${SSH_PUBKEY_FILE%.pub} sops decrypt ...)"
