# Working in server-bootstrap

## README contract

- Use a single table with Command and Description columns. Give each runnable command its own row and a short description of what it does.
- Include only commands that download a repository script and pipe it to `bash` or `sudo bash`. Put local commands and supporting guidance in `AGENTS.md` or the relevant command's `--help`.
- Escape pipes in Markdown table cells. After editing the README, check that each rendered command can be copied independently and passes `bash -n`.

## Bashly

- Edit command definitions and handlers in `src/<script>/`. Use `initialize.sh` for script-specific functions and `src/lib/` for shared functions. Read `.agents/skills/bashly/SKILL.md` when changing a command or regenerating scripts.
- Regenerate each changed command from the repository root. Use all six source directories after changing a shared partial. Include the generated `dist/` scripts with the source changes.

  ```bash
  (
      set -e
      for source in bootstrap warpgate netbird docker node-exporter security-audit; do
          docker run --rm --user "$(id -u):$(id -g)" --volume "$PWD:/app" \
              -e "BASHLY_SOURCE_DIR=src/$source" dannyben/bashly generate --env production
      done
  )
  ```
- Setup and SSH finalization can cross a sudo boundary. When adding a helper or variable used across that boundary, update the definitions forwarded by `run_with_sudo` in `src/lib/server.sh`.
- Validate generated scripts with `bash -n` and `--help`. Run the lifecycle and NetBird tests under `tests/` for setup, audit, or firewall changes. Use mocked host commands for verification.

## Server changes

- Setup targets Ubuntu hosts with no existing UFW policy. Use the provisioning console or an unrecorded IPv4 SSH session. Keep the original session open through finalization. Warpgate may record sudo password input.
- Preserve existing users and passwords. Preview firewall changes and require explicit approval before applying them. Back up UFW before mutation. Keep `--harden` additive on active UFW. Finalize temporary SSH access only after verifying a fresh Warpgate session and confirming removal.
- Keep audits read-only with respect to system configuration. Use installed Lynis and Docker Bench tools, treat findings as advisory, and report scanner errors separately. Keep scanner output off stdout in Prometheus mode.
- For Node Exporter changes, preserve monitoring access from `65.21.236.56` and the deny for other remote TCP 9100 traffic. Verify access from the monitoring server and rejection from another source. Check Docker port publishing separately because published ports can bypass UFW.
