# Working in server-bootstrap

## README contract

- Keep `README.md` strictly command-only. Every nonblank line must be part of a fenced Bash command block.
- Include only commands people use to operate, verify, or build this repository. Keep alternatives in separate blocks so each block can be copied and run independently.
- Put explanations, prerequisites, warnings, and implementation guidance in `AGENTS.md` or the relevant command's `--help`. Keep headings, prose, tables, and explanatory shell comments out of the README.
- Before finishing a README edit, verify that every block contains a runnable command and passes `bash -n`.

## Bashly

- Edit command definitions and handlers in `src/<script>/`. Use `initialize.sh` for script-specific functions and `src/lib/` for shared functions. Read `.agents/skills/bashly/SKILL.md` when changing a command or regenerating scripts.
- After changing a command, run the README generation command for its source directory. Regenerate all commands after changing a shared partial. Include the generated `dist/` scripts with the source changes.
- Setup and SSH finalization can cross a sudo boundary. When adding a helper or variable used across that boundary, update the definitions forwarded by `run_with_sudo` in `src/lib/server.sh`.
- Validate generated scripts with `bash -n` and `--help`. Run the lifecycle and NetBird tests under `tests/` for setup, audit, or firewall changes. Use mocked host commands for verification.

## Server changes

- Setup targets Ubuntu hosts with no existing UFW policy. Use the provisioning console or an unrecorded IPv4 SSH session. Keep the original session open through finalization. Warpgate may record sudo password input.
- Preserve existing users and passwords. Preview firewall changes and require explicit approval before applying them. Back up UFW before mutation. Keep `--harden` additive on active UFW. Finalize temporary SSH access only after verifying a fresh Warpgate session and confirming removal.
- Keep audits read-only with respect to system configuration. Use installed Lynis and Docker Bench tools, treat findings as advisory, and report scanner errors separately. Keep scanner output off stdout in Prometheus mode.
- For Node Exporter changes, preserve monitoring access from `65.21.236.56` and the deny for other remote TCP 9100 traffic. Verify access from the monitoring server and rejection from another source. Check Docker port publishing separately because published ports can bypass UFW.
