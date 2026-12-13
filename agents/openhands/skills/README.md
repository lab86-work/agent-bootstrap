# agents/openhands/skills/

OpenHands skills, one folder (or file) per skill, uploaded to the OpenHands
skills directory on the server.

Deploy behavior:

- Set up on install and updated on every update (`install.sh`).
- Skills that exist only on the server are left untouched; there is no
  prune/delete step.
- Each skill still needs the layout OpenHands itself expects — verify in
  TODO phase 0 before adding the first real skill.

TODO phase 0: verify the exact skills directory path on the server, and
whether the native service loads skills from a directory at all.
