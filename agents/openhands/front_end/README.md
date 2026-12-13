# agents/openhands/front_end/

Frontend app for OpenHands, only if phase 0 verifies that the native
OpenHands install ships a separate frontend app instead of a built-in UI.

Planned behavior when a frontend exists:

- Source (or build output) lives here and is deployed by `install.sh` on
  install and refreshed on update.
- Build step (command, output directory) and serving path (agent static
  files vs Nginx) are recorded here once verified — never guessed.
- Nginx on port 80 is the single entry point either way.

Status: placeholder only. No frontend files yet; the folder stays empty
apart from this README until phase 0 confirms what OpenHands needs.
