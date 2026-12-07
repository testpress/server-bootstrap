# Server bootstrap

Interactive setup for newly provisioned Ubuntu servers.

## Run

On a fresh Ubuntu server, use the provisioning console or an unrecorded SSH session:

```bash
curl -fsSL https://raw.githubusercontent.com/testpress/server-bootstrap/main/bootstrap.sh | bash
```

Run the command as your SSH user. The script detects the connection before requesting sudo if needed.

## What it does

- Prompts for the hostname and skips the change if it already matches.
- Creates the `ubuntu` user if needed and adds it to the `sudo` group.
- Sets the `ubuntu` password with hidden input. Copy the project password from [Testpress Vault](https://vault.testpress.in). For a new project, use the [Vault password generator](https://vault.testpress.in/#/tools/generator) to generate a 16-character password and save it to the new project entry first.
- Adds the built-in Testpress Warpgate public key for `ubuntu`.
- Enables UFW with inbound traffic denied by default and SSH allowed from the Warpgate source `46.62.209.94` and, if needed, your temporary setup address. Prints the Warpgate target details and host fingerprint.
- Leaves application ports closed. Open them as needed during project deployment.
- Backs up UFW configuration and rules under `/var/lib/server-bootstrap/` before staging the firewall or removing temporary SSH access.
- Records completed steps in the root-only `/var/lib/server-bootstrap/steps.log`. Use `sudo bash bootstrap.sh --status` with a local copy to view progress.
- After an admin verifies the target and grants access, press Enter in the original session to reveal step 5. Press Enter again to approve removing the temporary SSH rule. Open a fresh Warpgate login as `ubuntu`, then press Enter in the original session within 90 seconds. Without confirmation, the script restores the rule. If you exit before finishing, rerun setup from the original admin session to resume.
