# Warpgate server setup

## Run

Start from the provisioning console or an unrecorded IPv4 SSH session. Use Ubuntu with no existing UFW policy. If UFW is installed, it must have `IPV6=yes` in `/etc/default/ufw`.

For a new server that needs hostname and `ubuntu` account setup:

```bash
curl -fsSL https://raw.githubusercontent.com/testpress/server-bootstrap/main/dist/bootstrap.sh | bash
```

For a server that already has an `ubuntu` account with sudo access:

```bash
curl -fsSL https://raw.githubusercontent.com/testpress/server-bootstrap/main/dist/warpgate.sh | bash
```

After verifying the target and granting access, connect through Warpgate and run the printed finalization command. Keep the original session open until it succeeds. Warpgate may record sudo password input.

## Add or edit scripts

Edit the Bashly config and command files under `src/<script>/`. Put script-specific functions in its `lib/` subdirectory and common functions in `src/lib/`.

To add a script, create a matching source directory with a `bashly.yml` and command file. Set `name` in `bashly.yml` to the desired output filename in `dist/`.

## Generate

From the repository root, run the command for the script you edited:

```bash
# src/bootstrap → dist/bootstrap.sh
docker run --rm --user "$(id -u):$(id -g)" --volume "$PWD:/app" \
    -e BASHLY_SOURCE_DIR=src/bootstrap dannyben/bashly generate --env production

# src/warpgate → dist/warpgate.sh
docker run --rm --user "$(id -u):$(id -g)" --volume "$PWD:/app" \
    -e BASHLY_SOURCE_DIR=src/warpgate dannyben/bashly generate --env production
```

If you edited `src/lib/`, run both commands. For a new script, use its source directory as `BASHLY_SOURCE_DIR`. Commit the generated files with the source changes.
