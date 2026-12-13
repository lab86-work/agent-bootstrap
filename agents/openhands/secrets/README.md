# agents/openhands/secrets/

SOPS-encrypted OpenHands secrets. One file per environment variable, and the
file name is the variable name in capitals, for example:

```text
agents/openhands/secrets/ANTHROPIC_API_KEY
agents/openhands/secrets/OPENAI_API_KEY
agents/openhands/secrets/OPENHANDS_API_KEY
```

Each file is a SOPS-encrypted dotenv file holding exactly
`NAME=value` for its own name. Encrypted files are committed and pushed;
plaintext values and private keys never are.

- Encryption recipient: an age key derived from the operator's current
  SSH key (`ssh-to-age` on `~/.ssh/id_ed25519.pub` by default). The
  matching private age key stays only on the operator machine.
- At deploy time the controller decrypts each file locally
  (`sops decrypt`) and passes the values over SSH as environment
  variables. The server never receives the private key. Decryption
  happens only on the operator machine, never on the server.
- Only the providers confirmed in TODO phase 0 get a file here. Add a
  file per new provider key, named after its environment variable.
- File names here are the contract: `deploy.sh` reads the variable name
  from the file name, so never rename a file to anything but the exact
  env var name.

Status: convention and folder only. No secret files yet, and no real
values anywhere in this repository.
