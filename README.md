# agent-bootstrap

Launch AI agents on remote **Ubuntu Server** machines over SSH: upload a Bash
script, run it on the server, and the agent is installed (or updated), running
under `systemd`, and reachable through Nginx on port 80.

Agents supported:

| Agent | Standard installer (to verify and pin at implementation time) | Default host |
| --- | --- | --- |
| Hermes | `curl -fsSL https://hermes-agent.nousresearch.com/install.sh \| bash` | `hermes.lan` |
| OpenClaw | `curl -fsSL https://openclaw.ai/install.sh \| bash`, or `npm install -g openclaw` | `openclaw.lan` |
| OpenHands | `curl -fsSL https://install.openhands.dev/install.sh \| sh`, or `uv tool install openhands --python 3.12` | `openhands.lan` |

> Installer URLs, flags, ports, and versions must be re-verified before any
> script is written. See [TODO.md](TODO.md), phase 0. Nothing in this README
> pins a version yet.

## How it works

1. You run the controller script on your own machine.
2. The controller connects over SSH to the target server. The SSH user
   defaults to your current user and can be overridden.
3. The controller uploads the remote Bash script(s) to the server and runs
   them there. No SSH is needed inside the Docker tests (see Testing).
4. The remote script (running as your normal SSH user, **without sudo**):
   - installs the agent natively with its standard installer, or updates it
     if the agent is already installed;
   - writes its systemd unit and its Nginx site definition as ready-to-apply
     files, and generates a separate **sudo script** on the server.
5. You run that generated sudo script once with `sudo` on the server. It does
   the privileged steps only: `apt update` and `apt upgrade`, installs Nginx,
   installs the systemd unit and the root-only secrets file, enables the
   service (so it starts after a reboot), installs the Nginx site on port 80,
   and reloads both services.
6. Secrets (API keys, tokens, SSH keys) are never stored in this repo. They
   are resolved from Proton Pass with the `pass-cli` CLI on your machine and
   passed to the remote script as environment variables (see Secrets).

### No sudo for the deploy user

The SSH user has no sudo rights, and the deploy scripts never call `sudo`.

- Everything the agent needs in user space (the agent itself, its config)
  is installed by the remote script as the SSH user.
- Steps that need root — `apt`, system systemd units in
  `/etc/systemd/system/`, the secrets file in `/etc/<agent>/`, and the Nginx
  site in `/etc/nginx/` — are collected into one generated Bash script,
  for example `~/agent-bootstrap-<agent>-sudo.sh` on the server
  (name configurable with `SUDO_SCRIPT_NAME`).
- The remote script prints the exact command to run it and exits without
  pretending the privileged steps are done.
- Re-running the deploy script regenerates the sudo script. Re-running the
  sudo script as root must be safe (idempotent) too.

There is **no SSL yet**. Nginx listens on plain port 80. Pushing SSL into the
Nginx config is the next iteration after the first working version.

## Layout (planned)

All scripts are Bash. Nothing else.

```text
bin/deploy.sh              Controller: SSH in, upload scripts, run remotely
remote/bootstrap.sh        Remote entry point: agent, staging, sudo script
remote/install-hermes.sh   Hermes install or update
remote/install-openclaw.sh OpenClaw install or update
remote/install-openhands.sh OpenHands install or update
remote/lib/common.sh       Shared helpers (staging, systemd, nginx, logging)
remote/systemd/            systemd unit templates
remote/nginx/              Nginx site templates (port 80, no SSL yet)
remote/sudo/               Template of the generated root script (apt, systemd, nginx)
config/agents.env.example  Non-secret defaults (hosts, ports, paths)
config/secrets.env.example Secret references only (pass:// URIs, no values)
tests/run-docker-tests.sh  Docker test runner (see Testing)
TODO.md                    Detailed implementation plan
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
| `HERMES_API_KEY`, `OPENCLAW_API_KEY`, `OPENHANDS_API_KEY` | none | Agent API keys, from Proton Pass |
| `ANTHROPIC_API_KEY`, `OPENAI_API_KEY` | none | Model provider keys, if the agent needs them |

Each agent by default gets its **own server**: `hermes.lan` runs Hermes,
`openclaw.lan` runs OpenClaw, and `openhands.lan` runs OpenHands. The same
scripts must also work when several agents share one server.

Agents are installed **natively** on the server. No Docker on the target
server. Docker is used only to test the scripts locally (see Testing).

## systemd and Nginx

- The deploy script writes the unit content; the generated sudo script
  installs it as `/etc/systemd/system/<agent>.service`, runs
  `systemctl daemon-reload`, and enables and starts it. The service must
  come back after a reboot with no user logged in.
- Secrets reach the service through a root-only environment file
  (`/etc/<agent>/<agent>.env`, mode `600`) named by an environment variable,
  loaded with `EnvironmentFile=`. The sudo script creates it from values the
  deploy script staged in a user-writable file. Secrets are never written
  into the unit file and never into the sudo script itself.
- Nginx gets one site per agent host name on port 80, proxying to
  `127.0.0.1:<AGENT_PORT>`. The sudo script runs `nginx -t` before reloading
  Nginx.
- No SSL in this iteration. Certificates arrive in the next iteration.

## Secrets: Proton Pass

Secrets live in Proton Pass, not in this repo and not in the scripts.

1. `config/secrets.env.example` contains only references, never values:

   ```text
   HERMES_API_KEY=pass://vault/agent-bootstrap/hermes/api-key
   OPENAI_API_KEY=pass://vault/agent-bootstrap/openai/api-key
   ```

2. On your machine, resolve and inject them with the Proton Pass CLI
   (`pass-cli run --env-file <file> -- <command>`). Authentication is through
   the system keyring or the `PROTON_PASS_*` environment variables that
   `pass-cli` itself reads — those values also stay out of the repo.
3. The controller receives the resolved values as environment variables and
   passes them to the remote script over the SSH session only. They are then
   written to the root-only systemd environment file on the server.
4. SSH keys follow the same rule: reference them by variable (`SSH_KEY`),
   never commit key material. `.env` files stay git-ignored.

## Testing with Docker

The scripts must be tested before they touch a real server. Tests run the
remote script inside a fresh Ubuntu container — no SSH inside Docker, the
script runs directly as the container's entry command.

```bash
./tests/run-docker-tests.sh            # all agents, Ubuntu server image
./tests/run-docker-tests.sh hermes     # one agent
```

Each test run must prove:

1. Fresh install: the agent binary/command exists and its service is enabled.
2. No-sudo path: the deploy script succeeds as a user without sudo, writes
   the systemd unit, the Nginx site, and the generated sudo script, and says
   plainly that the sudo script still has to be run.
3. Sudo script: running the generated script as root does the `apt` upgrade,
   installs the unit and the Nginx site, passes `nginx -t`, and enables and
   starts the service. Running it twice is safe.
4. Idempotency: running the deploy script a second time updates instead of
   breaking.
5. Update path: `--update` on an installed agent succeeds.
6. Nginx: port 80 answers for the agent host name
   (for example with `curl -H "Host: hermes.lan" http://127.0.0.1/`).
7. Reboot survival: the service is enabled (`systemctl is-enabled`) and, where
   the test container runs systemd as PID 1, active again after a restart.

Known constraint: a stock Docker container has no systemd as PID 1. The test
image must either run systemd properly (privileged, systemd as PID 1) or the
test must assert the unit file plus `is-enabled` state and say so plainly.
See [TODO.md](TODO.md), phase 5.

Tests use dummy secret values only. Real secrets are never needed to prove
the install, update, systemd, and Nginx steps.

## Rules for every script

- Bash only, `set -euo pipefail`, non-interactive (`DEBIAN_FRONTEND=noninteractive`).
- Target is Ubuntu Server. `apt update` and `apt upgrade` run inside the
  generated sudo script, on every install and every update.
- The deploy user has no sudo. Deploy scripts never call `sudo`; privileged
  steps go into the generated sudo script for the operator to run.
- Idempotent: a second run must be safe. Install if missing, update if present.
- Every variable comes from the environment, with the documented default.
- No secret values in the repo, in scripts, or in command-line arguments.
- Fail loudly: a failed step stops the run with a clear message.

## Status

Documentation only so far: this README and [TODO.md](TODO.md). No install
scripts exist yet. Next step is the TODO phase 0 verification, then the
remote scripts with Docker tests before any real server is touched.

