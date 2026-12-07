# Server bootstrap

Interactive setup for newly provisioned Ubuntu servers.

## Run

On a fresh Ubuntu server, use the provisioning console or an unrecorded SSH session:

```bash
curl -fsSL https://raw.githubusercontent.com/testpress/server-bootstrap/main/bootstrap.sh | sudo --preserve-env=SSH_CONNECTION bash
```

If sudo disallows preserving `SSH_CONNECTION`, replace the part after the pipe with `sudo bash -s -- --setup "${SSH_CONNECTION:-}"`.

## What it does

- Prompts for the hostname and skips the change if it already matches.
- Creates the `ubuntu` user if needed and adds it to the `sudo` group.
- Sets the `ubuntu` password with hidden input. Copy the project password from [Testpress Vault](https://vault.testpress.in). For a new project, generate a 24-character password in Vault and save it to the new project entry first.
- Adds the built-in Testpress Warpgate public key for `ubuntu`.
- Enables UFW with inbound traffic denied by default and SSH allowed from the Warpgate source `46.62.209.94` and, if needed, your temporary setup address. Prints the target host key and resume command.
- Leaves application ports closed. Open them as needed during project deployment.
- Records completed steps in the root-only `/var/lib/server-bootstrap/steps.log`. Use `sudo bash bootstrap.sh --status` with a local copy to view progress.
- After an admin verifies the target and grants access, run the resume command on the target in a fresh Warpgate session. It requires noninteractive sudo to avoid prompting for a password in the recording. It removes the temporary SSH rule and restores it automatically unless you confirm another login works.
