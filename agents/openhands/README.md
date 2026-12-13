# agents/openhands/

OpenHands native install and update on Ubuntu Server. The OpenHands process
runs natively under `systemd --user`; Docker on the server is only its
runtime prerequisite, never the way the agent itself is run.

Planned contents:

- `install.sh` — standard installer, or update if already installed.
  Runs as the SSH user, without sudo.
- `config.env.example` — OpenHands variables (non-secret defaults). Secrets
  stay SOPS-encrypted in `secrets/` (file name = env var name).
- `config/` — files deployed to the OpenHands config directory on the server,
  including model and provider settings rendered from environment variables.
- `skills/` — skill folders deployed to the OpenHands skills directory on the
  server; set up on install, updated on update.
- `front_end/` — separate frontend app, only where OpenHands has one (some
  agents ship a different app as front end); placeholder until verified.
- `systemd/` and `nginx/` — per-agent templates, only where OpenHands differs
  from the shared templates in `remote/`.

Default host: `openhands.lan`. Installer, service port, and update command
must be verified in TODO phase 0 before `install.sh` is written.

Status: `install.sh` implemented (bash -n + shellcheck clean); Docker verification pending (TODO phase 7).
