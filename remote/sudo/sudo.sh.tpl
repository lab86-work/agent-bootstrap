#!/usr/bin/env bash
# agent-bootstrap privileged setup for {{AGENT_NAME}} — generated on the
# server by the deploy script. REVIEW, then run: sudo <this-file>
# Safe to run twice. Never touches the systemd --user unit or the
# user's secrets file; those already live in the deploy user's home.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

AGENT_NAME="{{AGENT_NAME}}"
REMOTE_USER="{{REMOTE_USER}}"
SERVER_NAME="{{SERVER_NAME}}"
DEPLOY_HOME="{{DEPLOY_HOME}}"
STAGED_DIR="{{STAGED_DIR}}"
USE_SSL="{{USE_SSL}}"
SSL_DAYS="{{SSL_DAYS}}"

if [ "$(id -u)" -ne 0 ]; then
  echo "ERROR: run this script with sudo (as root)." >&2
  exit 1
fi

echo "==> apt update && apt upgrade"
apt-get update
apt-get upgrade -y

echo "==> prerequisites (curl, git, build tools, libatomic1 for staged node binaries)"
apt-get install -y ca-certificates curl git build-essential libatomic1

echo "==> Node.js 24 (NodeSource) — OpenClaw installer requires >=24.16"
if ! command -v node >/dev/null 2>&1 || [ "$(node -p 'process.versions.node.split(".")[0]' 2>/dev/null || echo 0)" -lt 24 ]; then
  curl -fsSL https://deb.nodesource.com/setup_24.x | bash -
  apt-get install -y nodejs
fi
node --version

echo "==> uv (system-wide; agents install their tools as the deploy user)"
if ! command -v uv >/dev/null 2>&1; then
  curl -LsSf https://astral.sh/uv/install.sh | UV_INSTALL_DIR=/usr/local/bin sh
fi
uv --version

echo "==> Docker (server prerequisite/runtime only; agents never run in Docker)"
apt-get install -y docker.io docker-compose-v2
systemctl enable --now docker
usermod -aG docker "$REMOTE_USER"
echo "NOTE: 'docker' group membership is effectively root-equivalent."
echo "It applies to fresh sessions and the user service manager"
echo "(linger restart or re-login). Verify afterwards with:"
echo "  id && docker ps"

echo "==> linger for $REMOTE_USER (user services start at boot, no login)"
loginctl enable-linger "$REMOTE_USER"
loginctl show-user "$REMOTE_USER" --property=Linger

echo "==> Nginx site for $SERVER_NAME (port 80, no SSL yet)"
apt-get install -y nginx
if [ "$USE_SSL" = "1" ]; then
  echo "==> TLS certificate for $SERVER_NAME (internal self-signed; .lan names)"
  apt-get install -y openssl
  install -d -m 700 /etc/nginx/ssl
  CRT="/etc/nginx/ssl/agent-bootstrap-$AGENT_NAME.crt"
  KEY="/etc/nginx/ssl/agent-bootstrap-$AGENT_NAME.key"
  if [ ! -f "$CRT" ] || [ ! -f "$KEY" ] || ! openssl x509 -checkend $((30 * 86400)) -noout -in "$CRT" >/dev/null 2>&1; then
    openssl req -x509 -newkey rsa:2048 -nodes -days "$SSL_DAYS" \
      -subj "/CN=$SERVER_NAME" -addext "subjectAltName=DNS:$SERVER_NAME" \
      -keyout "$KEY" -out "$CRT"
    chmod 600 "$KEY"
    echo "generated $CRT (days=$SSL_DAYS)"
  else
    echo "existing certificate still valid for >30 days: $CRT"
  fi
fi
SITE_SRC="$STAGED_DIR/nginx/$AGENT_NAME.conf"
SITE_DST="/etc/nginx/sites-available/agent-bootstrap-$AGENT_NAME.conf"
if [ ! -f "$SITE_SRC" ]; then
  echo "ERROR: staged Nginx site not found: $SITE_SRC" >&2
  exit 1
fi
install -m 644 "$SITE_SRC" "$SITE_DST"
ln -sf "$SITE_DST" "/etc/nginx/sites-enabled/agent-bootstrap-$AGENT_NAME.conf"
nginx -t
systemctl enable --now nginx
systemctl reload nginx

echo "==> done: ${AGENT_NAME} privileged setup complete"
echo "Service (as $REMOTE_USER):  systemctl --user status $AGENT_NAME"
echo "Logs:                       journalctl --user -u $AGENT_NAME"
if [ "$USE_SSL" = "1" ]; then
  echo "URL:                        https://$SERVER_NAME/  (http redirects to https)"
else
  echo "URL:                        http://$SERVER_NAME/"
fi
echo "Docker check (fresh login): id && docker ps"
