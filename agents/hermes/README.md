# agents/hermes/

Hermes native install and update on Ubuntu Server.

Planned contents:

- `install.sh` — standard installer, or update if already installed.
  Runs as the SSH user, without sudo.
- `config.env.example` — Hermes variables (non-secret defaults). Secrets
  stay SOPS-encrypted in `secrets/` (file name = env var name).
- `config/` — files deployed to the Hermes config directory on the server,
  including model and provider settings rendered from environment variables.
- `skills/` — skill folders deployed to the Hermes skills directory on the
  server; set up on install, updated on update.
- `front_end/` — separate frontend app, only where Hermes has one (some
  agents ship a different app as front end); placeholder until verified.
- `systemd/` and `nginx/` — per-agent templates, only where Hermes differs
  from the shared templates in `remote/`.

Default host: `hermes.lan`. Installer, port, and update command are
candidates in the top-level README and must be verified in TODO phase 0
before `install.sh` is written.

Status: `install.sh` implemented (bash -n + shellcheck clean); Docker verification pending (TODO phase 7).
