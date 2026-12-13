# TODO — agent-bootstrap

Detailed plan. Work top to bottom. A phase is done only when its checks pass.

Hard rules for all phases:

- Bash only, `set -euo pipefail`, non-interactive everywhere.
- Target: Ubuntu Server. Docker is for tests only; agents are installed
  natively on the server, never in Docker there.
- The SSH deploy user has **no sudo**. Deploy scripts never call `sudo`.
  Privileged steps go into a generated sudo script that the operator runs
  manually with `sudo` on the server.
- Every run does `apt update` and `apt upgrade` (inside the sudo script).
- Idempotent: run any script twice; the second run installs nothing new,
  updates what exists, and exits cleanly.
- Every needed variable is an environment variable with a documented default.
- No secret values in this repo, in any script, or in command-line arguments.
- Standard upstream installers only; pin the exact command after phase 0.

## Phase 0 — Verify the facts before any code

Do not write install scripts until every item here is checked against the
official docs or a throwaway Ubuntu machine/container. Installer commands
found online disagree with each other; treat them as candidates, not truth.

- [ ] Hermes: confirm the official installer URL and its non-interactive
      flags; confirm it must run as the normal user (not root) and why.
- [ ] Hermes: binary name and path after install; install directory;
      version command; update command or re-run-installer behaviour.
- [ ] Hermes: how it runs as a service (gateway/web UI), which local port it
      listens on, and which config files and API-key environment variables
      it reads.
- [ ] OpenClaw: choose the one standard installer (official install script
      vs `npm install -g openclaw`) and record why. Confirm Node.js version
      requirement and how a no-sudo user installs it (user prefix, not
      global root install).
- [ ] OpenClaw: onboarding in non-interactive mode; confirm the gateway
      port (reported as 18789 — verify); confirm what
      `openclaw onboard --install-daemon` creates (a systemd *user* unit)
      and decide how that maps to our system unit (see phase 3).
- [ ] OpenClaw: update command; config directory; API-key variables.
- [ ] OpenHands (native, no Docker on the server): choose the one standard
      installer (official install script vs `uv tool install openhands
      --python 3.12`). Confirm the Python 3.12 requirement and how the
      no-sudo user gets `uv`.
- [ ] OpenHands: confirm how it is served as a long-running service — web
      port (if any), start command, config files, API-key variables.
- [ ] OpenHands open question: its sandbox/runtime may still want Docker
      internally even for a native install. Verify this. If native serving
      truly needs Docker, stop and decide with the operator before coding
      that agent; do not silently add Docker to the server.
- [ ] Proton Pass CLI (`pass-cli`): confirm install method, login
      (interactive and non-interactive), `pass-cli run --env-file <file>`
      syntax, and the `pass://vault/item/field` reference format on the
      installed version.
- [ ] Confirm supported Ubuntu version(s): Ubuntu Server 24.04 LTS first;
      note anything that also claims 22.04 support.
- [ ] Record all verified facts (installer URL, flags, binary path, port,
      update command, config paths) in the README agent table and in this
      file, replacing every "candidate" mentioned there.

## Phase 1 — Skeleton, config, and shared helpers

- [ ] Create the planned layout from the README:
      `bin/`, `remote/`, `remote/lib/`, `remote/systemd/`, `remote/nginx/`,
      `remote/sudo/`, `config/`, `tests/`.
- [ ] `config/agents.env.example`: non-secret defaults only —
      `REMOTE_USER` (default: current `$USER`), `HERMES_HOST=hermes.lan`,
      `OPENCLAW_HOST=openclaw.lan`, `OPENHANDS_HOST=openhands.lan`,
      `AGENTS`, `SSH_OPTS`, `SUDO_SCRIPT_NAME`, per-agent ports and install
      dirs once phase 0 confirms them.
- [ ] `config/secrets.env.example`: only `pass://` references, one line per
      secret (agent API keys, model provider keys). No real values, ever.
- [ ] Add local env files (`.env`, resolved secrets) to `.gitignore`;
      confirm with `git check-ignore` and `git status` that they stay out.
- [ ] `remote/lib/common.sh`: logging with a prefix, `die()` on failure,
      "already installed?" detection helpers, template rendering of the
      systemd unit and Nginx site from environment variables.
- [ ] `bin/deploy.sh` skeleton: parse agent name, `--init`/`install`,
      `--update`, `--user`, `--host`; resolve `REMOTE_USER` and the
      per-agent host from the environment; fail early with a clear message
      if the agent name or host is unknown.

## Phase 2 — Controller: SSH in, upload, run remotely

- [ ] `bin/deploy.sh` connects with `ssh [-i "$SSH_KEY"] "$REMOTE_USER@$HOST"`.
      Default user is the current user; `--user` and `REMOTE_USER` override.
- [ ] Upload the remote scripts and templates with `scp` (or `rsync` if
      available) into a staging directory on the server
      (for example `~/agent-bootstrap/<agent>/`), created if missing.
- [ ] Run the remote script over SSH with the environment passed through
      stdin/environment only — never secret values in argv, never
      `echo $SECRET` in logs.
- [ ] Print a final summary: what was installed or updated, the generated
      sudo script path, and the exact `sudo` command the operator must run.
- [ ] Support `all`: deploy hermes, openclaw, openhands in order; continue
      past one agent's failure only if explicitly requested, else stop.

## Phase 3 — Remote install/update scripts (no sudo)

One script per agent: `remote/install-hermes.sh`,
`remote/install-openclaw.sh`, `remote/install-openhands.sh`. Each follows
the same shape:

- [ ] Detect state: agent command missing → install mode; present →
      update mode. `--update` forces update mode; `--init` forces install.
- [ ] Install mode: run the phase-0-verified standard installer,
      non-interactively, as the SSH user, into the user-owned
      `INSTALL_DIR`. No `sudo`, no writes outside the user's home/staging.
- [ ] Update mode: run the agent's own update path (or re-run the official
      installer per phase 0). Never uninstall-and-reinstall as the update.
- [ ] After install/update: stage the rendered files the sudo script needs
      in the user's staging directory — systemd unit, Nginx site, and a
      `chmod 600` staged secrets file built from the environment variables.
      Secrets exist only in that staged file and, after the sudo script
      runs, in `/etc/<agent>/<agent>.env` (mode 600). Never in the unit,
      never in the sudo script.
- [ ] Generate the per-agent sudo script (phase 4) from
      `remote/sudo/` templates plus the rendered values, make it executable,
      and print the operator command:
      `sudo ~/agent-bootstrap-<agent>-sudo.sh`
- [ ] Exit status stays honest: if the sudo script has not run yet, the
      summary says "privileged setup still pending", not "done".

Systemd unit (rendered by the deploy script, installed by the sudo script):

- [ ] System unit at `/etc/systemd/system/<agent>.service` with
      `ExecStart` pointing at the user-installed binary,
      `EnvironmentFile=/etc/<agent>/<agent>.env`, `Restart=on-failure`,
      `WantedBy=multi-user.target` — so it starts after reboot with nobody
      logged in. (A `systemd --user` unit needs linger and a live user
      session model; use it only if phase 0 proves the agent needs it, and
      then the sudo script must also enable linger.)
- [ ] The unit runs as a dedicated service user or as the deploy user —
      decide in phase 0 per agent and record it; never as root.

## Phase 4 — Generated sudo script (run by the operator)

Template in `remote/sudo/`, rendered per agent on the server. The operator
reviews and runs it with `sudo`. It must be safe to run twice.

- [ ] `set -euo pipefail`, `DEBIAN_FRONTEND=noninteractive`.
- [ ] `apt update && apt upgrade` — on install and on update runs alike.
- [ ] Install prerequisites from phase 0 (for example Node.js, Python 3.12,
      `uv`, `curl`) and Nginx itself, if missing.
- [ ] Create `/etc/<agent>/` (mode 700, root-owned); install the staged
      secrets file as `/etc/<agent>/<agent>.env` (mode 600) from the staged
      copy; remove or leave the staged copy per the phase 3 choice — record
      which, and warn the operator either way.
- [ ] Install the systemd unit, `systemctl daemon-reload`,
      `systemctl enable --now <agent>`, then check
      `systemctl is-active <agent>` and print `journalctl -u <agent>` hints
      on failure.
- [ ] Install the Nginx site (phase 5), run `nginx -t`, reload Nginx.
- [ ] Print a closing summary: service state, `http://<host>/` URL, and the
      log command. No secrets printed.

## Phase 5 — Nginx reverse proxy on port 80 (no SSL yet)

- [ ] One site per agent host: `hermes.lan`, `openclaw.lan`,
      `openhands.lan` by default (from `SERVER_NAME` / per-agent host env).
- [ ] `listen 80`, `proxy_pass` to `127.0.0.1:<AGENT_PORT>`, standard proxy
      headers (`Host`, `X-Real-IP`, `X-Forwarded-For`), and WebSocket upgrade
      headers where the agent's phase 0 notes say they are needed.
- [ ] Idempotent site handling: re-running replaces the site file for that
      host name only; never touches other sites or the default site except
      to avoid a port/name clash, which must fail loudly instead.
- [ ] `nginx -t` must pass before reload; on failure the sudo script stops
      and leaves the previous working config in place.

## Phase 6 — Secrets plumbing (Proton Pass)

- [ ] Document the operator flow in the README:
      `pass-cli run --env-file config/secrets.env.example -- ./bin/deploy.sh hermes`
      (exact flags confirmed in phase 0).
- [ ] The controller passes resolved values to the remote script over SSH
      as environment variables only; the remote script stages them into the
      mode-600 secrets file (phase 3). Values never appear in argv, logs,
      generated scripts, or this repo.
- [ ] SSH key handling by variable (`SSH_KEY` path on the operator machine);
      key material is never copied into the repo or the server by the
      deploy scripts.
- [ ] A pre-commit sanity check (script or documented manual step): no
      `.env` file, no `pass-cli` session/token files, and no staged secret
      files are ever tracked by git.

## Phase 7 — Docker tests (no SSH inside Docker)

Tests run the remote script directly in a fresh Ubuntu container. Docker
exists only here, never on the target server.

- [ ] `tests/Dockerfile` / test image based on Ubuntu Server 24.04 with
      systemd as PID 1 (privileged container), or — if that proves
      impractical — an image that asserts unit/Nginx files statically and
      says plainly that live-service and reboot checks did not run.
- [ ] `tests/run-docker-tests.sh <agent|all>`: build, start, copy the repo
      scripts in, create a no-sudo test user, and run the remote deploy
      script **as that user** (no SSH; `docker exec -u <user>` or entrypoint).
- [ ] Assert phase 3 output as the no-sudo user: agent installed or updated,
      unit and Nginx site staged, sudo script generated and executable,
      summary names the pending `sudo` command.
- [ ] Run the generated sudo script as root inside the container; assert:
      `apt` upgrade ran, `/etc/<agent>/<agent>.env` is mode 600,
      `systemctl is-enabled` and `is-active` pass, `nginx -t` passes.
- [ ] Assert reachability: `curl -H "Host: <host>" http://127.0.0.1/` returns
      the agent's expected response on port 80.
- [ ] Idempotency: run deploy + sudo script a second time; same assertions
      still pass and nothing duplicates (no duplicate units, sites, or env
      entries).
- [ ] Update path: run with `--update` on the installed agent; assertions pass.
- [ ] Reboot survival where systemd is PID 1: restart the container and
      assert the service is active again without any manual start.
- [ ] Tests use dummy secret values only and no real API keys; a test that
      needs a real key is broken by definition.
- [ ] One agent at a time first (`hermes`), then `all` green, before any
      real server is touched.

## Phase 8 — First real-server run

- [ ] Pick one agent and one staging server (start with `hermes.lan`).
- [ ] Run the controller with real Proton Pass secrets; run the generated
      sudo script as the operator.
- [ ] Verify on the server: `systemctl status`, `journalctl -u <agent>`,
      `curl -H "Host: <host>" http://127.0.0.1/`, and from another machine
      `curl http://<host>/` using the LAN name.
- [ ] Reboot the real server; verify the agent is back without login and
      port 80 serves it. This is the acceptance test for systemd + Nginx.
- [ ] Repeat for OpenClaw and OpenHands once Hermes is green end to end.
- [ ] Update this TODO and the README with the as-built commands, ports,
      paths, and any phase 0 corrections.

## Phase 9 — Next iteration: SSL in Nginx (not now)

- [ ] Decide certificate source for `*.lan` names (internal CA vs public
      names) — plain public CAs will not issue for `.lan`.
- [ ] Add `USE_SSL`, certificate path, and key path variables; site template
      gains `listen 443 ssl` plus HTTP→HTTPS redirect, still rendered from
      the environment, still applied by the sudo script.
- [ ] Renewal path (systemd timer or cron, inside the sudo script scope).
- [ ] Extend Docker tests: HTTPS answers on 443, HTTP redirects, and the
      no-SSL mode still passes.

## Open questions to settle in phase 0

- [ ] OpenHands native service shape, and whether it needs Docker at run
      time internally (see phase 0). If it does, that conflicts with
      "no Docker on the server" and needs an explicit operator decision.
- [ ] Does any agent require a systemd *user* service (linger) instead of a
      system service? Decide per agent from phase 0 evidence.
- [ ] One agent per server is the default (`hermes.lan`, `openclaw.lan`,
      `openhands.lan`). Confirm nothing in the scripts assumes exclusivity,
      so several agents on one host keep working.
- [ ] Fixed agent versions for reproducibility, or always latest from the
      standard installer? Record the choice per agent in phase 0.

## Definition of done (first working version)

- [ ] `./bin/deploy.sh <agent>` installs or updates the agent on a fresh or
      existing Ubuntu Server over SSH, run as a user without sudo.
- [ ] The generated sudo script, run once by the operator, completes apt,
      systemd, and Nginx setup; re-running everything changes nothing unsafe.
- [ ] The agent answers on `http://<host>/` (port 80) and is still running
      after a server reboot.
- [ ] Docker tests for all three agents are green, including the no-sudo,
      idempotency, update, and reboot checks.
- [ ] No secret value exists anywhere in the repo; `git status` shows only
      intended files.
