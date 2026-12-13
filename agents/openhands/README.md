# agents/openhands/

OpenHands native install and update on Ubuntu Server. The OpenHands process
runs natively under `systemd --user`; Docker on the server is only its
runtime prerequisite, never the way the agent itself is run.

Planned contents:

- `install.sh` — standard installer, or update if already installed.
  Runs as the SSH user, without sudo.
- `config.env.example` — OpenHands variables (non-secret defaults). Secrets
  stay in `config/secrets.env.example` as `pass://` references.
- `systemd/` and `nginx/` — per-agent templates, only where OpenHands differs
  from the shared templates in `remote/`.

Default host: `openhands.lan`. Installer, service port, and update command
must be verified in TODO phase 0 before `install.sh` is written.

Status: folder and config example only. No install script yet.
