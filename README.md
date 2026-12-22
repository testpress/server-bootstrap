# Testpress server setup

## Available commands

| Task | Command |
| --- | --- |
| Bootstrap a new Ubuntu server with hostname, account, and Warpgate setup | `curl -fsSL https://raw.githubusercontent.com/testpress/server-bootstrap/main/dist/bootstrap.sh \| bash` |
| Set up Warpgate on a server with an existing `ubuntu` sudo account | `curl -fsSL https://raw.githubusercontent.com/testpress/server-bootstrap/main/dist/warpgate.sh \| bash` |
| Show recorded Warpgate setup steps from a local checkout | `sudo bash dist/warpgate.sh --status` |
| Finalize Warpgate access | Run the `--finalize-ssh` command printed by setup from the new Warpgate session. |
| Set up NetBird separately | `curl -fsSL https://raw.githubusercontent.com/testpress/server-bootstrap/main/dist/netbird.sh \| sudo bash` |
| Restore the resolver link saved by NetBird setup from a local checkout | `sudo bash dist/netbird.sh --rollback-dns` |

For Warpgate setup, start from the provisioning console or an unrecorded IPv4 SSH session. Use Ubuntu with no existing UFW policy. If UFW is installed, it must have `IPV6=yes` in `/etc/default/ufw`. Keep the original session open until finalization succeeds. Warpgate may record sudo password input.

## NetBird

New-server bootstrap offers NetBird setup after staging Warpgate.

Run on Ubuntu with an active, boot-enabled `systemd-resolved` (systemd 248 or later), existing upstream DNS, and its stub or uplink symlink at `/etc/resolv.conf`. For a custom resolver or an existing NetBird connection with different settings, review the host configuration before running setup.

Use a one-time setup key for a peer group with **managed DNS, only the `netbird.selfhosted` zone, and no primary nameserver**. NetBird applies split DNS natively through systemd-resolved. Keep that policy in place for these servers. The script verifies the DNS scope, default routes, upstreams, both control-plane connections, and an accessible peer name. It discovers peers from NetBird status and tries up to five names, starting with connected peers.

The script disables NetBird firewall management to preserve the host firewall. In this mode the host firewall must enforce any required traffic restrictions on the NetBird interface. Use an unrecorded terminal to enter a new setup key.

Resolver rollback restores the previous link if setup switched it to the stub. For persistent rollback of NetBird’s native DNS scope, disable DNS management for the peer in NetBird. A failed verification can disconnect a session started by setup and suspend its boot startup until the next successful run.

### Test public DNS with NetBird stopped

Use a non-production server and connect through its console or direct SSH. Replace the example peer with a name the server can resolve.

```bash
resolvectl --cache=no query example.com
resolvectl --cache=no query peer.netbird.selfhosted

(
    trap 'sudo systemctl start netbird.service' EXIT
    sudo systemctl stop netbird.service &&
        resolvectl --cache=no query example.com &&
        getent ahosts example.com
)

sudo netbird status
resolvectl --cache=no query peer.netbird.selfhosted
```

Public DNS should work while the agent is stopped. After it starts, wait for Management and Signal to reconnect and check private DNS again.

## Add or edit scripts

Edit the Bashly config and command files under `src/<script>/`. Put script-specific functions in its `initialize.sh` and shared functions in `src/lib/`.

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

# src/netbird → dist/netbird.sh
docker run --rm --user "$(id -u):$(id -g)" --volume "$PWD:/app" \
    -e BASHLY_SOURCE_DIR=src/netbird dannyben/bashly generate --env production
```

If you edited `src/lib/`, run all three commands. For a new script, use its source directory as `BASHLY_SOURCE_DIR`. Commit the generated files with the source changes.
