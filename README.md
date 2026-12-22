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

Run from the repository root:

```bash
alias bashly='docker run --rm -it --user $(id -u):$(id -g) --volume "$PWD:/app" dannyben/bashly'

bashly generate --env production
docker run --rm --user "$(id -u):$(id -g)" --volume "$PWD:/app" \
    -e BASHLY_SOURCE_DIR=src/warpgate dannyben/bashly generate --env production
```

For a new script, set `BASHLY_SOURCE_DIR` to its source directory. Bashly writes to `dist/`. Regenerate both scripts after editing common functions and commit the generated files with the sources.
