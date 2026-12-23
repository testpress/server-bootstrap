# Working in server-bootstrap

## README contract

- Use a single table with Command and Description columns. Give each runnable command its own row and a short description of what it does.
- Include only commands that download a repository script and pipe it to `bash` or `sudo bash`. Put local commands and supporting guidance in `AGENTS.md` or the relevant command's `--help`.
- Escape pipes in Markdown table cells. After editing the README, check that each rendered command can be copied independently and passes `bash -n`.

## Bashly

- Edit command definitions and handlers in `src/<script>/`. Use `initialize.sh` or `src/<script>/lib/` for script-specific functions, `src/lib/core/` for functions shared by all scripts, and `src/lib/<module>/` for feature modules shared by a subset of scripts. Read `.agents/skills/bashly/SKILL.md` when changing a command or regenerating scripts.
- Regenerate scripts from the repository root with `scripts/generate.sh` so each `dist/*.sh` bundles only the modules it uses. Include the generated `dist/` scripts with the source changes.

  ```bash
  bash scripts/generate.sh
  ```
- Setup and SSH finalization can cross a sudo boundary. When adding a helper or variable used across that boundary, update the definitions forwarded by `run_with_sudo` in `src/lib/core/server.sh`.
- Validate generated scripts with `bash -n` and `--help`. Run the lifecycle and NetBird tests under `tests/` for setup, audit, or firewall changes. Use mocked host commands for verification.

## Server changes

- Setup supports pristine Ubuntu hosts and (when confirmed) existing UFW policies via additive Warpgate and optional Node Exporter rules. Use the provisioning console or an unrecorded IPv4 SSH session. Keep the original session open through finalization. Warpgate may record sudo password input.
- Preserve existing users and passwords. Preview firewall changes and require explicit approval before applying them. Back up UFW before mutation. Keep `--harden` additive on active UFW. Finalize temporary SSH access only after verifying a fresh Warpgate session and confirming removal.
- Keep audits read-only with respect to system configuration. In text mode, install missing Lynis (and Docker Bench when Docker is installed) before scanning; keep `--prometheus` mode strictly read-only with no installs or scanner output on stdout. Treat findings as advisory and report scanner errors separately.
- For Node Exporter changes, preserve monitoring access from `65.21.236.56` and the deny for other remote TCP 9100 traffic. Verify access from the monitoring server and rejection from another source. Check Docker port publishing separately because published ports can bypass UFW.
