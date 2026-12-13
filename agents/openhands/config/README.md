# agents/openhands/config/

Files copied to the OpenHands configuration directory on the server.

Deploy behavior:

- Copied on install and refreshed on every update (`install.sh`).
- Copy only; files that exist only on the server are left untouched.
- No secret values in these files. Secrets arrive through the mode-600
  `~/.config/openhands/openhands.env` environment file instead.
- Model and provider settings are part of this configuration: templates
  here are rendered from `MODEL_PROVIDER` and `MODEL_NAME`, and the
  provider API key comes from the secrets file (for example
  `ANTHROPIC_API_KEY` or `OPENAI_API_KEY`).

TODO phase 0: verify the exact target directory on the server and which
config files OpenHands reads. Add example files here once verified.

Forgejo: this agent reaches the local Forgejo at `FORGEJO_URL`
(default `http://forgejo.lan`); its per-server token arrives as
`FORGEJO_TOKEN` through the secrets env file (see ../secrets/).
