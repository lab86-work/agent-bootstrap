# agents/hermes/

Hermes native install and update on Ubuntu Server.

Planned contents:

- `install.sh` — standard installer, or update if already installed.
  Runs as the SSH user, without sudo.
- `config.env.example` — Hermes variables (non-secret defaults). Secrets
  stay in `config/secrets.env.example` as `pass://` references.
- `systemd/` and `nginx/` — per-agent templates, only where Hermes differs
  from the shared templates in `remote/`.

Default host: `hermes.lan`. Installer, port, and update command are
candidates in the top-level README and must be verified in TODO phase 0
before `install.sh` is written.

Status: folder and config example only. No install script yet.
