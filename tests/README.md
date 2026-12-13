# tests/

Docker tests for the remote scripts. No SSH inside Docker: the remote script
runs directly as a no-sudo user in a fresh Ubuntu container.

Planned:

- `run-docker-tests.sh` — build the test image, run install, sudo-script,
  idempotency, update, Nginx, and reboot-survival checks per agent.

Not implemented yet. See [../TODO.md](../TODO.md) phase 7.
