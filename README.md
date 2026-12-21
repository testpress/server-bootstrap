# Server bootstrap

Interactive setup for newly provisioned Ubuntu servers.

## Run

Use a fresh Ubuntu server with no existing UFW policy. If UFW is already installed, it must have `IPV6=yes` in `/etc/default/ufw`. Start from the provisioning console or an unrecorded IPv4 SSH session.

**Warpgate may record the sudo password during finalization, even when input is hidden.**

```bash
curl -fsSL https://raw.githubusercontent.com/testpress/server-bootstrap/main/bootstrap.sh | bash
```

Run the command as your SSH user. The script detects the connection before requesting sudo if needed.

## What it does

- Prompts for the hostname and skips the change if it already matches.
- Creates the `ubuntu` user if needed and adds it to the `sudo` group.
- Sets the `ubuntu` password with hidden input. Copy the project password from [Testpress Vault](https://vault.testpress.in). For a new project, use the [Vault password generator](https://vault.testpress.in/#/tools/generator) to generate a 16-character password and save it to the new project entry first.
- Adds the built-in Testpress Warpgate public key for `ubuntu`.
- Sets the default open-file limits for systemd services.
- Enables UFW with inbound traffic denied by default and SSH allowed from the Warpgate source `46.62.209.94` and, if needed, your temporary setup address. Prints the Warpgate target details and host fingerprint.
- Leaves application ports closed. Open them as needed during project deployment.
- Backs up UFW configuration and rules under `/var/lib/server-bootstrap/` before staging the firewall or removing temporary SSH access.
- Records completed steps in the root-only `/var/lib/server-bootstrap/steps.log`. Use `sudo bash bootstrap.sh --status` with a local copy to view progress.
- After an admin verifies the target and grants access, log in through Warpgate as `ubuntu` and run the printed finalize command. Sudo may prompt for a password, which Warpgate may record. Press Enter to back up UFW and remove the temporary SSH rule. The script prints the final rules immediately. Keep the original admin session open until you finish.

Docker-published ports can bypass UFW’s normal inbound rules. Review Docker’s port bindings and firewall policy before publishing a port.

If SSH access is lost, use the provisioning console. UFW backups are in `/var/lib/server-bootstrap/ufw-*`. Current versions finalize without a rollback timer, but wait if an older run still has one pending.

## Open-file limits

Bootstrap writes `DefaultLimitNOFILE=65536:524288` to `/etc/systemd/system.conf.d/60-server-bootstrap-nofile.conf`. The first number is the soft limit (65536 open file descriptors) and the second is the hard limit (524288). On Lumberjack, PgBouncer inherited a soft limit of 1024 and a hard limit of 524288, then reported expected use of 1412 file descriptors.

Bootstrap reloads the system manager with `systemctl daemon-reload` without restarting services. Services that inherit the default pick it up on their next start. A service's own `LimitNOFILE=` takes precedence. SSH login sessions and containers can have separate limits.

Verify the new default by starting a transient system service without an override:

```bash
sudo systemd-run --wait --pipe --collect /bin/sh -c 'ulimit -Sn; ulimit -Hn'
```

Expect `65536` for the soft limit followed by `524288` for the hard limit.

### Raise the limit for a service

If a service needs more than 65536 descriptors, use `sudo systemctl edit <unit>` to set a limit for its workload. The example below sets a soft limit of 131072 and retains the 524288 hard limit. If the override already has a `LimitNOFILE=` setting, update it in place.

```ini
[Service]
LimitNOFILE=131072:524288
```

During the planned restart window, reload the unit configuration and restart the service. Then check both the limits systemd supplies and the limits of the running process.

```bash
unit=your-service.service
sudo systemctl daemon-reload
sudo systemctl restart "$unit"
systemctl show "$unit" -p LimitNOFILESoft -p LimitNOFILE -p MainPID
pid=$(systemctl show "$unit" -p MainPID --value)
if [ "$pid" -gt 0 ]; then
    sudo grep '^Max open files' "/proc/$pid/limits"
fi
```

For this example, expect `LimitNOFILESoft=131072` and `LimitNOFILE=524288`. The `Max open files` row shows the process's actual soft and hard limits. If `MainPID=0`, check the service status before verifying its process limits.
