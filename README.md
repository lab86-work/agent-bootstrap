# agent-bootstrap

Launch AI agents on remote **Ubuntu Server** machines over SSH: upload a Bash
script, run it on the server, and the agent is installed (or updated), running
under `systemd`, and reachable through Nginx on port 80.

Agents supported:

| Agent | Standard installer (to verify and pin at implementation time) | Default host |
| --- | --- | --- |
| Hermes | `curl -fsSL https://hermes-agent.nousresearch.com/install.sh \| bash -s -- --non-interactive --skip-browser --skip-computer-use --no-gateway-service`; update `hermes update`; web port 9119 | `hermes.lan` |
| OpenClaw | `curl -fsSL https://openclaw.ai/install.sh \| bash -s -- --no-onboard --no-prompt` (npm, Node 24.16+ via sudo-script prerequisite); update `openclaw update`; gateway port 18789 | `openclaw.lan` |
| OpenHands | `uv tool install openhands --python 3.12`; update `uv tool upgrade openhands`; native `openhands web` on port 12000 (the standalone binary's `web` is broken; `serve` runs Docker and is not used) | `openhands.lan` |

> Verified against the official installer scripts and docs on 2026-12-13;
> see [TODO.md](TODO.md) phase 0. Installed-binary subcommands are
> re-confirmed in the Docker tests (phase 7).

## How it works

1. You run the controller script on your own machine.
2. The controller connects over SSH to the target server. The SSH user
   defaults to your current user and can be overridden.
3. The controller uploads the remote Bash script(s) to the server and runs
   them there. No SSH is needed inside the Docker tests (see Testing).
4. The remote script (running as your normal SSH user, **without sudo**):
   - installs the agent natively with its standard installer, or updates it
     if the agent is already installed;
   - installs the agent as a **`systemd --user` service** (in
     `~/.config/systemd/user/`) and enables and starts it with
     `systemctl --user`;
   - copies the agent's `config/` folder (including model and provider
     settings rendered from environment variables) and `skills/` folder
     to the server — set up on install, refreshed on every update — and
     deploys its `front_end/` app where the agent has a separate one;
   - writes its Nginx site definition as a ready-to-apply file and generates
     a separate **sudo script** on the server.
5. You run that generated sudo script once with `sudo` on the server. It does
   the privileged steps only: `apt update` and `apt upgrade`, installs Nginx,
   Docker, and other prerequisites, enables **linger** for your user
   (`loginctl enable-linger`, see below), installs the Nginx site on port 80,
   and reloads Nginx.
6. Secrets (API keys, tokens) live SOPS-encrypted in each agent's
   `secrets/` folder — one file per environment variable, the file name in
   capitals — are decrypted only on your machine, and are passed to the
   remote script as environment variables (see Secrets).

### No sudo for the deploy user

The SSH user has no sudo rights, and the deploy scripts never call `sudo`.

- Everything the agent needs in user space (the agent itself, its config,
  its `systemd --user` unit, and its secrets file) is installed by the remote
  script as the SSH user. No root needed for any of it.
- Steps that need root — `apt`, installing Docker, enabling linger for the
  user, and the Nginx site in `/etc/nginx/` — are collected into one
  generated Bash script,
  for example `~/agent-bootstrap-<agent>-sudo.sh` on the server
  (name configurable with `SUDO_SCRIPT_NAME`).
- The remote script prints the exact command to run it and exits without
  pretending the privileged steps are done.
- Re-running the deploy script regenerates the sudo script. Re-running the
  sudo script as root must be safe (idempotent) too.

### systemd --user and linger

All `systemctl` commands run with `--user`, against the SSH user's own
service manager. The unit lives in `~/.config/systemd/user/<agent>.service`.

A user service manager normally starts only after that user logs in. To make
the agent start at boot and survive reboots with nobody logged in, linger must
be enabled for the user. That is a privileged step, so the generated sudo
script runs `sudo loginctl enable-linger <REMOTE_USER>` (as root:
`loginctl enable-linger <user>`). Without linger the agent would not come
back after a reboot — the Docker tests check for exactly this.

By default Nginx listens on plain port 80. Set `USE_SSL=1` to terminate
TLS instead: the generated sudo script creates an internal self-signed
certificate for the host name (public CAs do not issue for `.lan` names),
Nginx serves 443 and redirects 80 to it, and the certificate regenerates
when it is within 30 days of expiry. The Docker tests cover both modes.

## Layout (planned)

All scripts are Bash. Nothing else.

`bin/` holds the operator scripts, `remote/` the shared server machinery,
and each agent has its own folder under `agents/` with its install script
and config. Some agents ship a different app as front end, so each agent
also has a `front_end/` folder; it holds a real app only where phase 0
verifies a separate frontend, and stays a placeholder otherwise. The
folder structure exists now; the scripts inside it are planned, not
written yet.

```text
bin/README.md                Operator scripts live here (deploy.sh planned)
bin/deploy.sh                Controller: SSH in, upload scripts, run remotely
remote/bootstrap.sh          Remote entry point: agent, staging, sudo script
remote/lib/common.sh         Shared helpers (staging, systemd, nginx, logging)
remote/systemd/              Shared systemd --user unit templates
remote/nginx/                Shared Nginx site templates (port 80, no SSL yet)
remote/sudo/                 Template of the generated root script (apt, Docker, linger, nginx)
agents/hermes/               Hermes: install.sh, config/ (incl. model/provider), skills/, front_end/, secrets/
agents/openclaw/             OpenClaw: install.sh, config/ (incl. model/provider), skills/, front_end/, secrets/
agents/openhands/            OpenHands: install.sh, config/ (incl. model/provider), skills/, front_end/, secrets/
config/agents.env.example    Global non-secret defaults (user, hosts)
agents/<agent>/secrets/      SOPS-encrypted secrets, file name = env var name (capitals)
tests/run-docker-tests.sh    Docker test runner (see Testing)
TODO.md                      Detailed implementation plan
```

## Usage (planned)

One agent on its default host:

```bash
./bin/deploy.sh hermes
./bin/deploy.sh openclaw
./bin/deploy.sh openhands
```

All three agents:

```bash
./bin/deploy.sh all
```

Update only (no fresh install attempt beyond the agent's own updater):

```bash
./bin/deploy.sh hermes --update
```

The remote script detects an existing installation by itself: missing means
install, present means update. `--update` skips the install path entirely.

Override the target or user without editing any file:

```bash
REMOTE_USER=ubuntu HERMES_HOST=my-server.lan ./bin/deploy.sh hermes
./bin/deploy.sh hermes --user ubuntu --host my-server.lan
```

## Configuration: environment variables

Every needed variable is an environment variable. Defaults live in
`config/agents.env.example`; copy values into your shell or a local,
uncommitted env file. No variable is hardcoded in a script.

### Controller (your machine)

| Variable | Default | Meaning |
| --- | --- | --- |
| `REMOTE_USER` | current user (`$USER`) | SSH user on the target server |
| `SSH_KEY` | SSH agent / default key | Identity file for SSH, if needed |
| `SSH_OPTS` | empty | Extra `ssh`/`scp` options |
| `HERMES_HOST` | `hermes.lan` | Server for Hermes |
| `OPENCLAW_HOST` | `openclaw.lan` | Server for OpenClaw |
| `OPENHANDS_HOST` | `openhands.lan` | Server for OpenHands |
| `AGENTS` | `hermes openclaw openhands` | Agents for `all` |
| `SUDO_SCRIPT_NAME` | `agent-bootstrap-<agent>-sudo.sh` | Name of the generated root script on the server |

### Remote (target server, set by the controller)

| Variable | Default | Meaning |
| --- | --- | --- |
| `AGENT_NAME` | from the controller | Agent to install or update |
| `AGENT_ACTION` | `auto` | `auto`, `install`, or `update` |
| `AGENT_PORT` | per agent (see TODO) | Local port the agent listens on |
| `SERVER_NAME` | the agent host name | Nginx `server_name` |
| `INSTALL_DIR` | per agent (see TODO) | Where the agent is installed |
| `SERVICE_NAME` | per agent | systemd unit name |
| `MODEL_PROVIDER` | none (required) | LLM provider for the agent, e.g. `anthropic` or `openai`; exact values per agent verified in TODO phase 0 |
| `MODEL_NAME` | none (required) | Model identifier for that provider; exact format per agent verified in TODO phase 0 |
| `HERMES_API_KEY`, `OPENCLAW_API_KEY`, `OPENHANDS_API_KEY` | none | Agent API keys, SOPS-encrypted in `agents/<agent>/secrets/` |
| `ANTHROPIC_API_KEY`, `OPENAI_API_KEY` | none | Model provider keys, if the agent needs them |

Each agent by default gets its **own server**: `hermes.lan` runs Hermes,
`openclaw.lan` runs OpenClaw, and `openhands.lan` runs OpenHands. The same
scripts must also work when several agents share one server.

Agents are installed **natively** on the server and run as native processes
under `systemd --user` — never inside a container. Docker **is** installed
on the target server (by the sudo script) because agents such as OpenHands
need the Docker daemon at run time for their own sandboxes. The agent itself
always stays native. Docker is also used locally to test the scripts
(see Testing).

## systemd --user and Nginx

- The deploy script installs the unit itself as
  `~/.config/systemd/user/<agent>.service`, then runs
  `systemctl --user daemon-reload`, `systemctl --user enable --now <agent>`,
  and checks `systemctl --user is-active <agent>`. Every `systemctl` call
  uses `--user`; there are no system services.
- Linger (enabled by the sudo script) makes the user service manager start
  at boot, so the enabled service comes back after a reboot with no user
  logged in. Logs are read with `journalctl --user -u <agent>`.
- Docker is the one exception to "no system services": the Docker daemon
  installed by the sudo script runs system-wide, because agents such as
  OpenHands use it for their sandboxes. The agents themselves never run in
  Docker. The sudo script adds the deploy user to the `docker` group so the
  native agent process can reach the daemon — note that `docker` group
  membership is effectively root-equivalent on the server.
- Secrets reach the service through a user-owned environment file
  (`~/.config/<agent>/<agent>.env`, mode `600`) named by an environment
  variable, loaded with `EnvironmentFile=`. The deploy script creates it
  from the environment. Secrets are never written into the unit file and
  never into the sudo script itself.
- Nginx gets one site per agent host name on port 80, proxying to
  `127.0.0.1:<AGENT_PORT>`. The sudo script runs `nginx -t` before reloading
  Nginx.
- SSL is opt-in with `USE_SSL=1` (internal self-signed cert, HTTP->HTTPS redirect); default is plain port 80.

## Models and providers

Each agent is configured with a model provider and a model, from the
environment:

- Defaults: `MODEL_PROVIDER=pennyrouter`, `MODEL_NAME=openrouter/pair/low`,
  `MODEL_BASE_URL=http://gateway.srv.lan/v1`. PennyRouter is the single
  provider for all agents: a custom OpenAI-compatible gateway (matched
  against the existing server configs, checked 2026-12-13). Per agent the
  name differs: Hermes uses provider `custom` + `base_url`, OpenClaw uses
  provider id `pennyrouter` (`openai-completions`), OpenHands/LiteLLM uses
  the `openai/` prefix against the same base URL. The key is
  `PENNYROUTER_API_KEY` in each agent's `secrets/` folder.
  Per-agent rendering differs (Hermes `model.*` keys, OpenClaw
  `provider/model` ref, OpenHands `LLM_MODEL`/`LLM_BASE_URL`).
- The provider API key (`ANTHROPIC_API_KEY`, `OPENAI_API_KEY`, or another
  provider confirmed in phase 0) comes from the SOPS-encrypted
  `agents/<agent>/secrets/` folder — never from the config files in
  `agents/<agent>/config/`.
- On install and on update, the deploy script renders the agent's
  `config/` templates with these values, copies `config/` and `skills/`
  to the server (server-only files are left untouched), validates the
  result where the agent offers a check command, and only then restarts
  the `systemd --user` service. An unknown provider or model fails loudly
  before any restart.

## Secrets: SOPS with your SSH key

Secrets are encrypted with [SOPS](https://github.com/getsops/sops) to an age
recipient derived from your current SSH key. There is no paid vault and no
server-side secret store.

1. Each agent folder holds its secrets, one file per environment variable,
   the file name being the variable name in capitals — for example
   `agents/hermes/secrets/ANTHROPIC_API_KEY` or
   `agents/openclaw/secrets/OPENAI_API_KEY`. Each file is a SOPS-encrypted
   dotenv file holding `NAME=value` for its own name. Encrypted files are
   committed and pushed; plaintext values are never committed.
2. The recipient is your current SSH public key itself, by default
   `~/.ssh/id_ed25519.pub`: SOPS accepts an `ssh-ed25519` key directly as
   an age recipient (proven round-trip). Decryption uses the matching
   private key through `SOPS_AGE_SSH_PRIVATE_KEY_FILE`, which stays only
   on your machine. Your SSH private key itself is never copied anywhere.
3. At deploy time the controller decrypts each file locally with
   `sops decrypt` — decryption happens only on your machine, never on the
   server — and passes the values to the remote script over the SSH session
   as environment variables. The remote script writes them to the mode-600
   `systemd --user` environment file on the server.
4. Placeholders: each `agents/<agent>/secrets/` folder contains tracked
   `<ENV_VAR_NAME>.example` files (empty values). Copy one to the same name
   without `.example`, fill in the real value, then encrypt in place with
   `bin/encrypt-secrets.sh <agent>` (SOPS to your current SSH public key).
   Plaintext files are git-ignored; commit the encrypted result with the
   printed `git add -f` command. The script skips empty and already
   encrypted files and never prints values.
5. Forgejo: every agent gets `FORGEJO_URL` (default `http://forgejo.lan`)
   and a per-server `FORGEJO_TOKEN` secret the same way.
6. SSH keys for connecting follow the same rule: reference them by variable
   (`SSH_KEY`), never commit key material. Plaintext `.env` files stay
   git-ignored. Rotating the SSH key means re-encrypting every `secrets/` file
   to the new public key. With the old private key available
   (`SOPS_AGE_SSH_PRIVATE_KEY_FILE` pointing at it), rotation is:

   ```bash
   export SOPS_AGE_SSH_PRIVATE_KEY_FILE=~/.ssh/id_ed25519   # old key first
   NEW_PUB="$(cat ~/.ssh/id_ed25519_new.pub)"                # new public key
   for f in agents/*/secrets/*; do
     [ -f "$f" ] && [ "$(basename "$f")" != README.md ] || continue
     sops decrypt --input-type dotenv --output-type dotenv "$f" \
       | sops encrypt --age "$NEW_PUB" --input-type dotenv --output-type dotenv /dev/stdin > "$f.tmp"
     mv "$f.tmp" "$f"
   done
   ```

## Testing with Docker

The scripts must be tested before they touch a real server. Tests run the
remote script inside a fresh Ubuntu container — no SSH inside Docker, the
script runs directly as the container's entry command.

```bash
./tests/run-docker-tests.sh            # all agents, Ubuntu server image
./tests/run-docker-tests.sh hermes     # one agent
```

Each test run must prove:

1. Fresh install: the agent binary/command exists and its `systemd --user`
   service is enabled (`systemctl --user is-enabled`).
2. No-sudo path: the deploy script succeeds as a user without sudo, installs
   the user unit and the secrets file, writes the Nginx site and the
   generated sudo script, and says plainly that the sudo script still has
   to be run.
3. Sudo script: running the generated script as root does the `apt` upgrade,
   installs Docker, enables linger for the test user, installs the Nginx
   site, and passes `nginx -t`. Running it twice is safe. (Running a Docker
   daemon inside the test container needs a privileged container; where
   that is not possible the test must say so plainly instead of passing
   silently.)
4. Idempotency: running the deploy script a second time updates instead of
   breaking.
5. Update path: `--update` on an installed agent succeeds.
6. Nginx: port 80 answers for the agent host name
   (for example with `curl -H "Host: hermes.lan" http://127.0.0.1/`).
7. Reboot survival: linger is enabled for the user and the service is
   enabled, and, where the test container runs systemd as PID 1, the
   `--user` service is active again after a container restart with no
   login.

Known constraint: a stock Docker container has no systemd as PID 1. The test
image must either run systemd properly (privileged, systemd as PID 1) or the
test must assert the unit file plus `systemctl --user is-enabled` state and
say so plainly.
See [TODO.md](TODO.md), phase 5.

Tests use dummy secret values only. Real secrets are never needed to prove
the install, update, systemd, and Nginx steps.

## Rules for every script

- Bash only, `set -euo pipefail`, non-interactive (`DEBIAN_FRONTEND=noninteractive`).
- Target is Ubuntu Server. `apt update` and `apt upgrade` run inside the
  generated sudo script, on every install and every update.
- The deploy user has no sudo. Deploy scripts never call `sudo`; privileged
  steps go into the generated sudo script for the operator to run.
- `systemctl` always runs as `systemctl --user` on the server. System
  services are not used. Linger keeps user services alive across reboots.
- Idempotent: a second run must be safe. Install if missing, update if present.
- Every variable comes from the environment, with the documented default.
- No secret values in the repo, in scripts, or in command-line arguments.
- Fail loudly: a failed step stops the run with a clear message.

## Status

All three agents pass the full Docker test cycle (install as a no-sudo
user, generated sudo script, idempotent re-run, update, and reboot with
linger): Hermes and OpenHands answer 200 on port 80 behind Nginx;
OpenClaw answers from loopback with its documented proxy-attribution 403
(non-loopback LAN clients pass attribution; verified by design, re-checked
in the phase 8 server run). Fresh-server flow: deploy, run the generated
sudo script, then deploy once more. Next step is the phase 8 run on a
real staging server (Ubuntu, reachable by SSH) — no real server has been
touched yet; SSL is the iteration after that.

