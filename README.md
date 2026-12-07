# Server bootstrap

Interactive setup for newly provisioned Ubuntu servers.

## Run

From a terminal on the server, run:

```bash
curl -fsSL https://raw.githubusercontent.com/testpress/server-bootstrap/main/bootstrap.sh | sudo bash
```

## What it does

- Prompts for the hostname and skips the change if it already matches.
- Creates the `ubuntu` user if needed and adds it to the `sudo` group.
- Sets the `ubuntu` password with hidden input. Copy the project password from [Testpress Vault](https://vault.testpress.in). For a new project, create a vault entry and save a generated password there first.
