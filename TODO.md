# TODO — agent-bootstrap

Detailed plan. Work top to bottom. A phase is done only when its checks pass.

Hard rules for all phases:

- Bash only, `set -euo pipefail`, non-interactive everywhere.
- Target: Ubuntu Server. Docker **is installed on the server** (the agents
  need the daemon at run time, e.g. OpenHands sandboxes), but no agent runs
  inside a container: agents are installed and run natively under
  `systemd --user`. Docker is also used locally for tests.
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

Verified 2026-12-13 against the official installer scripts, upstream
config examples, upstream docs, and hands-on probes. Items marked
"confirm in Docker" must be re-checked against the installed binaries in
phase 7 and corrected here if they differ.

- [x] Hermes installer: `https://hermes-agent.nousresearch.com/install.sh`
      with `--non-interactive --skip-browser --skip-computer-use
      --no-gateway-service` (we render our own `--user` unit; foreground
      command `hermes gateway run`). Default channel `stable`.
      Runs as the normal user; installs uv/Python itself.
- [x] Hermes paths: `HERMES_HOME=~/.hermes`, checkout
      `~/.hermes/hermes-agent`, binary `~/.hermes/hermes-agent/.hermes/bin/hermes`
      published to `~/.local/bin/hermes`. Update: `hermes update`.
- [x] Hermes config: `~/.hermes/config.yaml` with `model.default`,
      `model.provider` (`auto`, `anthropic`, `openai-codex`, `nous`, ...),
      `model.base_url`; seeded from `cli-config.yaml.example`. API keys in
      `~/.hermes/.env` (mode 600), e.g. `ANTHROPIC_API_KEY`,
      `OPENROUTER_API_KEY`, `OPENAI_API_KEY`. Skills dir `~/.hermes/skills`.
- [x] Hermes web: built-in dashboard on port 9119, loopback bind (docs say
      deprecated/slated for removal — confirm the installed binary's serve
      command in Docker, phase 7). `front_end/` stays a placeholder.
- [x] OpenClaw installer (chosen): official
      `https://openclaw.ai/install.sh`, npm method (default), with
      `--no-onboard --no-prompt`. Node must be `>=24.16 <25` or `>=26.1`;
      the installer would sudo-install Node, so the generated sudo script
      installs Node 24 (NodeSource) as a prerequisite first.
- [x] OpenClaw paths: npm user prefix `~/.npm-global`, binary
      `~/.npm-global/bin/openclaw`; config `~/.openclaw/openclaw.json`
      (JSON5), workspace `~/.openclaw/workspace`, skills
      `<workspace>/skills` (then `<workspace>/.agents/skills`).
      Update: `openclaw update`.
- [x] OpenClaw gateway: default port 18789 (`--port` >
      `OPENCLAW_GATEWAY_PORT` > `gateway.port` > 18789), foreground
      `openclaw gateway --port 18789` suitable for our own `--user` unit
      (installer-created daemon unit not used). Models are `provider/model`
      refs in config (confirm the exact `config set` keys in Docker).
      Built-in Control UI; `front_end/` stays a placeholder.
- [x] OpenHands installer (chosen): `uv tool install openhands --python 3.12`
      (binary `~/.local/bin/openhands`). The standalone binary installer
      (v1.14.0) is NOT used: its `web` command fails in the packaged binary
      (`textual_serve/static` missing — observed hands-on), and
      `openhands serve` would run the GUI in Docker, which the design
      forbids for the agent process.
- [x] OpenHands service: native `openhands web --host 127.0.0.1 --port 12000`
      (upstream default bind `0.0.0.0:12000`; we pass loopback explicitly).
      LLM via env `LLM_MODEL` / `LLM_API_KEY` / `LLM_BASE_URL`, honored with
      the global `--override-with-envs` flag. Config dir `~/.openhands`
      (confirm in Docker). Docker daemon on the server is its runtime
      prerequisite.
- [x] Secrets with SOPS + current SSH key: `sops` 3.13.3 accepts an
      `ssh-ed25519` public key directly as an `--age` recipient — proven
      with a throwaway keypair encrypt/decrypt round-trip. Decrypt with
      `SOPS_AGE_SSH_PRIVATE_KEY_FILE` pointing at the SSH private key.
      No `ssh-to-age` conversion needed. Proton Pass discarded (paid).
- [x] Models/providers summary: Hermes `model.provider` + `model.default`
      + provider key in `.env`; OpenClaw `provider/model` ref + provider
      key env; OpenHands `LLM_MODEL=provider/model` + `LLM_API_KEY`.
      Our uniform env: `MODEL_PROVIDER`, `MODEL_NAME`, plus the provider
      key variable for the chosen provider.
- [x] Docker on the server: Ubuntu `apt` packages `docker.io` +
      `docker-compose-v2`, daemon enabled by the sudo script, deploy user
      added to the `docker` group (effectively root-equivalent — warned).
- [x] Ubuntu version: 24.04 LTS primary target for scripts and tests.
- [x] Confirmed in Docker (phase 7): `hermes dashboard` works (port 9119,
      Host-header validation requires the Nginx override); OpenClaw
      `config set` works for gateway.port/mode/trustedProxies, model refs
      are catalog-validated (dummy rejected, gateway uses runtime default
      and stays up); OpenHands `web` over uv works once `authlib` is added
      (upstream packaging gap). Dummy-model services stay up for all three.

## Phase 1 — Skeleton, config, and shared helpers

- [x] Create the folder structure: `bin/` for operator scripts, `remote/`
      (`lib/`, `systemd/`, `nginx/`, `sudo/`) for shared server machinery,
      `config/` for global examples, `tests/`, and one folder per agent
      under `agents/hermes/`, `agents/openclaw/`, `agents/openhands/`
      (each with its own `README.md`, `config.env.example`, `config/` and
      `skills/` folders for files deployed to the server, and a
      `front_end/` folder for a separate frontend app where the agent has
      one — placeholder until phase 0 verifies it — and a `secrets/`
      folder for SOPS-encrypted files named by env var).
- [x] `config/agents.env.example` created: non-secret global defaults —
      `REMOTE_USER` (empty = current `$USER`), `HERMES_HOST=hermes.lan`,
      `OPENCLAW_HOST=openclaw.lan`, `OPENHANDS_HOST=openhands.lan`,
      `AGENTS`, `SSH_OPTS`, `SUDO_SCRIPT_NAME`.
- [x] Fill per-agent `config.env.example` ports and install dirs once
      phase 0 confirms them (OpenClaw port 18789 is reported, unverified).
- [x] Per-agent `secrets/` folders created (`agents/<agent>/secrets/`):
      one SOPS-encrypted file per secret, file name = env var name in
      capitals. Encrypted files may be committed; plaintext values and
      private keys never. The old Proton Pass example file was removed.
- [x] Add local env files (`.env`, resolved secrets) to `.gitignore`;
      confirm with `git check-ignore` and `git status` that they stay out.
- [x] `remote/lib/common.sh`: logging with a prefix, `die()` on failure,
      "already installed?" detection helpers, template rendering of the
      systemd unit and Nginx site from environment variables.
- [x] `bin/deploy.sh` skeleton: parse agent name, `--init`/`install`,
      `--update`, `--user`, `--host`; resolve `REMOTE_USER` and the
      per-agent host from the environment; fail early with a clear message
      if the agent name or host is unknown.

## Phase 2 — Controller: SSH in, upload, run remotely

- [x] `bin/deploy.sh` connects with `ssh [-i "$SSH_KEY"] "$REMOTE_USER@$HOST"`.
      Default user is the current user; `--user` and `REMOTE_USER` override.
- [x] Upload the remote scripts and templates with `scp` (or `rsync` if
      available) into a staging directory on the server
      (for example `~/agent-bootstrap/<agent>/`), created if missing.
- [x] Run the remote script over SSH with the environment passed through
      stdin/environment only — never secret values in argv, never
      `echo $SECRET` in logs.
- [x] Print a final summary: what was installed or updated, the generated
      sudo script path, and the exact `sudo` command the operator must run.
- [x] Support `all`: deploy hermes, openclaw, openhands in order; continue
      past one agent's failure only if explicitly requested, else stop.

## Phase 3 — Remote install/update scripts (no sudo)

One script per agent, inside its own folder: `agents/hermes/install.sh`,
`agents/openclaw/install.sh`, `agents/openhands/install.sh`. Shared helpers
and templates stay in `remote/`. Each script follows the same shape:

- [x] Detect state: agent command missing → install mode; present →
      update mode. `--update` forces update mode; `--init` forces install.
- [x] Install mode: run the phase-0-verified standard installer,
      non-interactively, as the SSH user, into the user-owned
      `INSTALL_DIR`. No `sudo`, no writes outside the user's home/staging.
- [x] Update mode: run the agent's own update path (or re-run the official
      installer per phase 0). Never uninstall-and-reinstall as the update.
- [x] Configure models and providers: render the agent's `config/`
      templates with `MODEL_PROVIDER` and `MODEL_NAME` from the
      environment (plus the provider API key staged into the secrets
      file). Fail loudly on a missing or unknown provider/model. Where
      the agent has a config-check command, run it before restarting.
- [x] Deploy the front end: where phase 0 found a separate frontend app,
      build (or copy the verified build output from
      `agents/<agent>/front_end/`) and deploy it to its verified server
      location on install and update; where the UI is built in, skip this
      step and say so in the summary.
- [x] Deploy config and skills: copy `agents/<agent>/config/` to the
      phase-0-verified config directory and `agents/<agent>/skills/` to
      the verified skills directory on the server — on install and on
      every update. Copy only: files and skills that exist only on the
      server stay untouched (no delete/prune step).
- [x] After install/update: write the secrets file the service reads —
      `~/.config/<agent>/<agent>.env`, mode 600, built from the environment
      variables — and stage the rendered Nginx site for the sudo script.
      Secrets exist only in that file. Never in the unit, never in the
      sudo script.
- [x] Generate the per-agent sudo script (phase 4) from
      `remote/sudo/` templates plus the rendered values, make it executable,
      and print the operator command:
      `sudo ~/agent-bootstrap-<agent>-sudo.sh`
- [x] Exit status stays honest: if the sudo script has not run yet, the
      summary says "privileged setup still pending", not "done".

Systemd user unit (rendered and installed by the deploy script itself):

- [x] Every `systemctl` call on the server uses `--user`. No system units,
      no `/etc/systemd/system/`, no running the agent as root.
- [x] User unit at `~/.config/systemd/user/<agent>.service` with
      `ExecStart` pointing at the user-installed binary,
      `EnvironmentFile=%h/.config/<agent>/<agent>.env`,
      `Restart=on-failure`, `WantedBy=default.target`.
- [x] The deploy script runs `systemctl --user daemon-reload`,
      `systemctl --user enable --now <agent>`, and verifies
      `systemctl --user is-active <agent>`; on failure it prints
      `journalctl --user -u <agent>` output guidance and exits non-zero.
- [x] The unit runs as the deploy (SSH) user. That is the design: the
      operator owns the agent, its config, and its secrets file.

## Phase 4 — Generated sudo script (run by the operator)

Template in `remote/sudo/`, rendered per agent on the server. The operator
reviews and runs it with `sudo`. It must be safe to run twice.

- [x] `set -euo pipefail`, `DEBIAN_FRONTEND=noninteractive`.
- [x] `apt update && apt upgrade` — on install and on update runs alike.
- [x] Install prerequisites from phase 0 (for example Node.js, Python 3.12,
      `uv`, `curl`), Nginx itself, and **Docker** (phase 0 method), if
      missing. Docker is a server prerequisite only; no agent runs in a
      container.
- [x] Enable and start the Docker daemon (`systemctl enable --now docker`
      — the one system service in this design) and add the deploy user to
      the `docker` group: `usermod -aG docker <REMOTE_USER>`. Warn the
      operator that this group is effectively root-equivalent, and that
      the new membership applies to fresh sessions / the user service
      manager (linger restart or re-login), so verify with a fresh
      `id` and `docker ps` as that user before finishing.
- [x] Enable linger for the deploy user:
      `loginctl enable-linger <REMOTE_USER>`; verify with
      `loginctl show-user <REMOTE_USER> --property=Linger` → `Linger=yes`.
      This is what makes the `systemd --user` service (and the user's
      service manager) start at boot with nobody logged in, so the agent
      survives reboots. It is the one privileged step systemd needs.
- [x] Install the Nginx site (phase 5), run `nginx -t`, reload Nginx.
- [x] Print a closing summary: linger state, `http://<host>/` URL, and the
      log command `journalctl --user -u <agent>`. No secrets printed.
      Note: the sudo script never touches the user unit or the secrets
      file — both already live in the deploy user's home (phase 3).

## Phase 5 — Nginx reverse proxy on port 80 (no SSL yet)

- [x] One site per agent host: `hermes.lan`, `openclaw.lan`,
      `openhands.lan` by default (from `SERVER_NAME` / per-agent host env).
- [x] `listen 80`, `proxy_pass` to `127.0.0.1:<AGENT_PORT>`, standard proxy
      headers (`Host`, `X-Real-IP`, `X-Forwarded-For`), and WebSocket upgrade
      headers where the agent's phase 0 notes say they are needed.
- [x] Idempotent site handling: re-running replaces the site file for that
      host name only; never touches other sites or the default site except
      to avoid a port/name clash, which must fail loudly instead.
- [x] `nginx -t` must pass before reload; on failure the sudo script stops
      and leaves the previous working config in place.

## Phase 6 — Secrets plumbing (SOPS + current SSH key)

- [ ] Operator key setup (once, documented in the README): SOPS accepts
      the current SSH public key directly (`ssh-ed25519` recipient); keep the
      private age key only on the operator machine, mode 600, outside the
      repo (for example under `~/.config/sops/`). The SSH private key itself
      never leaves the operator machine.
- [x] Secret creation flow: for each needed variable, write a plaintext
      dotenv file containing exactly `NAME=value` outside git, encrypt it
      with `sops encrypt --age <recipient>` into
      `agents/<agent>/secrets/<NAME>` (file name = env var name, capitals),
      then delete the plaintext. Add SOPS creation rules (`.sops.yaml`)
      only with a placeholder recipient — never commit a real private key.
- [x] Loader in `bin/deploy.sh`: for every file in
      `agents/<agent>/secrets/`, take the variable name from the file name,
      decrypt locally with `sops decrypt`, and export the value. Decryption
      happens only on the operator machine — never on the server, never in
      Docker tests with real keys (tests use a throwaway age key + dummy
      values, or skip decryption).
- [x] Provider keys: one encrypted file per provider confirmed in phase 0
      (starting with `ANTHROPIC_API_KEY`, `OPENAI_API_KEY`), in each agent
      folder that uses that provider. The selected provider's key goes into
      the agent secrets file (phase 3); `MODEL_PROVIDER` / `MODEL_NAME`
      themselves are not secrets.
- [x] The controller passes decrypted values to the remote script over SSH
      as environment variables only; the remote script stages them into the
      mode-600 secrets file (phase 3). Values never appear in argv, logs,
      generated scripts, or plaintext in this repo.
- [x] SSH key handling by variable (`SSH_KEY` path on the operator machine);
      key material is never copied into the repo or the server by the
      deploy scripts.
- [ ] Rotation: when the SSH key changes, re-encrypt every
      `agents/<agent>/secrets/*` file to the new public key; the exact
      commands must be exercised by the operator once.
- [x] A pre-commit sanity check (script or documented manual step): no
      plaintext `.env` file, no private age/SSH key, and no decrypted
      output is ever tracked by git. Encrypted `secrets/*` files are the
      only secret artifacts allowed in the repo.

## Phase 7 — Docker tests (no SSH inside Docker)

Status 2026-12-13: ALL THREE agents PASSED the full Docker cycle
(install as no-sudo user, generated sudo script, idempotency rerun,
update path, container-restart reboot check with linger):
- Hermes: port 80 = 200 (dashboard; per-agent Nginx Host override).
- OpenClaw: gateway up behind Nginx; loopback test client gets 403
  proxy_attribution_required by design (non-loopback client required;
  gateway.trustedProxies=["127.0.0.1"] seeded) — verify with a LAN
  client in phase 8.
- OpenHands: port 80 = 200 (native `openhands web` via uv, with the
  observed-missing `authlib` dependency added at install).
Docker-findings fixed along the way: libatomic1 prerequisite, sudo
script generated before install (fresh-server flow is deploy, sudo,
deploy again), REMOTE_USER default, libpam-systemd in test image,
systemd --user bus setup, Hermes/OpenClaw per-agent Nginx templates,
OpenClaw gateway.mode seed + --bind loopback.
Each agent was run individually through the same harness code path
(`run-docker-tests.sh <agent>`); the `all` loop reuses it unchanged.
Host-side stub proofs (shellcheck, fake-ssh integration) also pass.

Tests run the remote script directly in a fresh Ubuntu container. This is
the second use of Docker (local testing); on the target server Docker is a
prerequisite the sudo script installs, while the agents still run natively.

- [x] `tests/Dockerfile` / test image based on Ubuntu Server 24.04 with
      systemd as PID 1 (privileged container), or — if that proves
      impractical — an image that asserts unit/Nginx files statically and
      says plainly that live-service and reboot checks did not run.
- [x] `tests/run-docker-tests.sh <agent|all>`: build, start, copy the repo
      scripts in, create a no-sudo test user, and run the remote deploy
      script **as that user** (no SSH; `docker exec -u <user>` or entrypoint).
- [x] Assert phase 3 output as the no-sudo user: agent installed or updated,
      `~/.config/systemd/user/<agent>.service` and
      `~/.config/<agent>/<agent>.env` (mode 600) written, Nginx site staged,
      sudo script generated and executable, summary names the pending
      `sudo` command.
- [x] Run the generated sudo script as root inside the container; assert:
      `apt` upgrade ran, Docker is installed and the test user can reach
      the daemon (privileged container required for Docker-in-Docker; if
      the environment cannot do that, assert the install steps and report
      the daemon check as not run — never as passed), linger is enabled
      for the test user
      (`loginctl show-user <user> --property=Linger` → `Linger=yes`),
      `systemctl --user is-enabled` and `is-active` pass for the test user,
      `nginx -t` passes.
- [x] Assert reachability: `curl -H "Host: <host>" http://127.0.0.1/` returns
      the agent's expected response on port 80.
- [x] Idempotency: run deploy + sudo script a second time; same assertions
      still pass and nothing duplicates (no duplicate units, sites, or env
      entries).
- [x] Update path: run with `--update` on the installed agent; assertions pass.
- [x] Reboot survival where systemd is PID 1: restart the container and,
      with no login as the test user, assert `systemctl --user is-active`
      passes again — linger plus the enabled user unit must do it alone.
- [x] Assert front-end deployment where applicable: a separate frontend
      app answers through Nginx port 80 for the agent host; built-in UIs
      answer at their verified route. Say plainly which case each agent is.
- [x] Assert config deployment: `config/` (with the dummy
      `MODEL_PROVIDER` / `MODEL_NAME` rendered in) and `skills/` arrive in
      the verified server directories; a changed skill file propagates on
      update, and a server-only extra file survives both install and update.
- [x] Tests use dummy secret values only and no real API keys; a test that
      needs a real key is broken by definition. If an agent refuses to
      start with a dummy model honestly, assert its config-check output
      instead and report the live-start check as not run.
- [x] One agent at a time first (`hermes`), then `all` green, before any
      real server is touched.

## Phase 8 — First real-server run

SECRETS GATE (hard rule from the operator, 2026-12-13): the running
agents on the three servers may be moved to this setup ONLY after all
secrets are configured correctly. Per agent, before any deploy:
1. Copy `PENNYROUTER_API_KEY.example` to `PENNYROUTER_API_KEY` and
   `FORGEJO_TOKEN.example` to `FORGEJO_TOKEN` in that agent's `secrets/`
   folder and fill the real values (other provider placeholders only if
   that provider is ever used; PennyRouter is the single provider).
2. Run `bin/encrypt-secrets.sh <agent>` (SOPS, current SSH public key).
3. Verify without printing values: `bin/deploy.sh <agent> --dry-run`
   (connects nowhere) must log `secret loaded: PENNYROUTER_API_KEY`
   and `secret loaded: FORGEJO_TOKEN`.
4. Commit the encrypted files with the printed `git add -f` commands.
Only then deploy: hermes first (deploy, operator sudo script, redeploy,
reboot verify), then openclaw, then openhands (Canvas decision above).

Server survey 2026-12-13 (read-only SSH as current user `lsk`):
all three servers exist with agents already installed and running.
- hermes.lan: Hermes v1.0.2, `hermes-gateway` user service active,
  config `model.provider=custom` (base `https://api.subq.ai/v1`, other
  entries via `http://gateway.srv.lan/v1`), Nginx `hermes.conf` active.
- openclaw.lan: OpenClaw 2026.12.9, `openclaw-gateway` active, provider
  `pennyrouter` at `http://gateway.srv.lan/v1`, model
  `pennyrouter/openrouter/pair/agent` (alias Low = `.../pair/low`),
  existing Nginx site active.
- openhands.lan: Agent Canvas running on :8000 (no systemd unit found),
  profiles under `~/.openhands/profiles/` (Low = `openhands/openrouter/pair/low`
  via the same gateway), Nginx site active (file named `onpenhands.lan`,
  server_name `openhands.lan`). DECISION NEEDED before deploying our
  OpenHands CLI-web unit there: keep Canvas, or switch to CLI web :12000.
Defaults now align with the servers: provider `custom`, model
`openrouter/pair/low`, base URL `http://gateway.srv.lan/v1`, Forgejo at
`http://forgejo.lan` with per-server `FORGEJO_TOKEN` secrets. Existing
configs are preserved (Hermes config is seed-only; OpenClaw sets keys on
the existing config and resolves the `pennyrouter` provider id).

- [ ] Pick one agent and one staging server (start with `hermes.lan`).
- [ ] Run the controller with secrets decrypted locally from SOPS; run the generated
      sudo script as the operator.
- [ ] Verify on the server: `systemctl --user status <agent>`,
      `journalctl --user -u <agent>`, linger still on
      (`loginctl show-user "$USER" --property=Linger`),
      `curl -H "Host: <host>" http://127.0.0.1/`, and from another machine
      `curl http://<host>/` using the LAN name.
- [ ] Reboot the real server; verify the agent is back without login and
      port 80 serves it. This is the acceptance test for systemd + Nginx.
- [ ] Repeat for OpenClaw and OpenHands once Hermes is green end to end.
- [ ] Update this TODO and the README with the as-built commands, ports,
      paths, and any phase 0 corrections.

## Phase 9 — SSL in Nginx (done, env-gated)

- [x] Certificate source decided: internal self-signed per host name,
      generated by the sudo script with openssl (public CAs do not issue
      for `.lan`). Cert/key live in `/etc/nginx/ssl/agent-bootstrap-<agent>.crt|.key`
      (key mode 600); regenerated when missing or within 30 days of expiry;
      `SSL_DAYS` (default 825) controls validity.
- [x] `USE_SSL=1` (default 0 = plain port 80, unchanged) selects the SSL
      templates (`remote/nginx/agent-ssl.conf.tpl` plus per-agent
      `*-ssl.conf.tpl` for Hermes/OpenClaw): `listen 443 ssl http2` with
      HTTP->HTTPS 301 redirect, still rendered from env vars, still applied
      by the sudo script.
- [x] Renewal path: the sudo script checks expiry on every run
      (`openssl x509 -checkend` 30 days) and regenerates when needed.
- [x] Docker-tested with `USE_SSL=1` on all three agents: existing
      certificate is detected and kept, HTTPS answers on 443, HTTP
      redirects 301, plain mode still passes (`USE_SSL` unset). The
      redirect server block must carry `server_name` or Ubuntu's default
      site wins port 80.

## Open questions to settle in phase 0

- [x] Docker on the server: decided — Docker is installed on target
      servers as a prerequisite/runtime (OpenHands sandboxes), while every
      agent process itself runs natively under `systemd --user`, never in
      a container. Remaining phase 0 detail: install method and version.
- [x] systemd model decided: `systemctl --user` on the server, with linger
      enabled by the sudo script so user services survive reboots. No
      system services. Per-agent detail (own rendered unit vs the unit an
      installer creates) is settled in phase 0.
- [x] One agent per server is the default (`hermes.lan`, `openclaw.lan`,
      `openhands.lan`), but nothing assumes exclusivity: every agent takes
      its host/port from env vars, and the local integration test deployed
      all three into one home. Several agents on one host keep working.
- [x] Versions track latest stable (Hermes `--channel stable`, OpenClaw
      npm latest with optional `AGENT_VERSION` pin, OpenHands uv latest).
      Pinning is available per deploy via env when reproducibility matters
      more than freshness.

## Definition of done (first working version)

- [ ] `./bin/deploy.sh <agent>` installs or updates the agent on a fresh or
      existing Ubuntu Server over SSH, run as a user without sudo.
- [ ] The generated sudo script, run once by the operator, completes apt,
      Docker install, linger, and Nginx setup; the agent itself runs
      natively under `systemctl --user` (never in a container);
      re-running everything changes nothing unsafe.
- [ ] The agent answers on `http://<host>/` (port 80) and is still running
      after a server reboot, with no user logged in (linger doing its job).
- [x] Each agent's model and provider are configured from environment
      variables; `config/` and `skills/` are deployed on install and
      refreshed on update, server-only files untouched.
- [x] Each agent's front end works through Nginx port 80: a separate
      `front_end/` app where the agent has one, its built-in UI otherwise.
- [x] Docker tests for all three agents are green, including the no-sudo,
      idempotency, update, and reboot checks.
- [x] No plaintext secret or private key exists anywhere in the repo
      (only SOPS-encrypted `secrets/*` files; verified: no PRIVATE KEY
      material in tracked files, secrets folders hold READMEs only);
      `git status` shows only intended files.
