# Testpress server setup

## Available commands

| Task | Command |
| --- | --- |
| Bootstrap a new Ubuntu server with hostname, account, and Warpgate setup | `curl -fsSL https://raw.githubusercontent.com/testpress/server-bootstrap/main/dist/bootstrap.sh \| bash` |
| Set up Warpgate on a server with an existing `ubuntu` sudo account | `curl -fsSL https://raw.githubusercontent.com/testpress/server-bootstrap/main/dist/warpgate.sh \| bash` |
| Install Docker separately | `curl -fsSL https://raw.githubusercontent.com/testpress/server-bootstrap/main/dist/docker.sh \| sudo bash` |
| Set up Node Exporter separately, installing Docker if needed | `curl -fsSL https://raw.githubusercontent.com/testpress/server-bootstrap/main/dist/node-exporter.sh \| sudo bash` |
| Set up NetBird separately | `curl -fsSL https://raw.githubusercontent.com/testpress/server-bootstrap/main/dist/netbird.sh \| sudo bash` |
| Run a server security audit | `curl -fsSL https://raw.githubusercontent.com/testpress/server-bootstrap/main/dist/security-audit.sh \| sudo bash` |
| Restore the resolver link saved by NetBird setup from a local checkout | `sudo bash dist/netbird.sh --rollback-dns` |

For Warpgate setup, start from the provisioning console or an unrecorded IPv4 SSH session. Use Ubuntu with no existing UFW policy. If UFW is installed, it must have `IPV6=yes` in `/etc/default/ufw`. Keep the original session open until finalization succeeds. Warpgate may record sudo password input.

## Node Exporter

Bootstrap offers Node Exporter after Warpgate. Standalone setup requires active, boot-enabled UFW with IPv6 support. It backs up the current rules and puts the allow for `65.21.236.56` and the deny for all other remote TCP 9100 traffic ahead of existing UFW rules. The container uses host networking with no Docker port publishing.

The Docker script installs Ubuntu’s `docker.io` package on hosts without Docker and uses the existing local Docker daemon otherwise. Node Exporter calls the same installer when needed.

From the monitoring server, check `curl --noproxy '*' --fail --max-time 5 http://<server-ip>:9100/metrics`. The request should return Node Exporter metrics. From a different remote address, the connection should fail.

## Set up, audit, and harden

| Operation | Use it to |
| --- | --- |
| `bootstrap.sh --setup` | Configure a new Ubuntu server. Existing `ubuntu` accounts keep their passwords and must already have sudo access. |
| `sudo bash dist/bootstrap.sh --audit` | Check the host after bootstrap and any additional service setup, or audit an existing server. |
| `sudo bash dist/bootstrap.sh --harden` | Preview and add missing SSH allow rules to an existing active UFW policy. |

### Run a server security audit

Install Lynis separately on Ubuntu with `sudo apt-get install lynis`. On Docker hosts, make the trusted [Docker Bench for Security](https://github.com/docker/docker-bench-security) executable available as `docker-bench-security.sh` on root's PATH. The audit reports missing tools and runs the checks it can with the tools already installed.

```bash
sudo bash dist/security-audit.sh
sudo bash dist/security-audit.sh --prometheus --ssh-port 22 > security-audit.prom
```

The audit writes Lynis findings to `/var/log/lynis-report.dat` and Docker Bench reports under `/var/log/server-bootstrap-audit/`. It also checks the Warpgate account and key, UFW and Warpgate's SSH allow, NetBird's connection and split DNS, and the Node Exporter firewall rules. Firewall rule checks inspect local configuration. Verify actual reachability from Warpgate and the monitoring server separately.

Findings are advisory. A scanner or probe error makes the command exit nonzero. With `--prometheus`, stdout contains a gauge for each check and stderr carries scanner output. The gauge reports scanner completion separately from configuration checks and does not summarize Docker Bench findings. A periodic job can publish the output to a configured Node Exporter textfile collector by writing a temporary file and renaming it after the run.

### Change SSH access

Setup previews its UFW plan and asks for approval before changing firewall rules. Enter any permanent SSH source addresses or CIDRs when prompted. To finalize setup, connect from a fresh Warpgate SSH session and run `--finalize-ssh`. Confirm removal of the bootstrap-owned temporary allow rule if one exists.

On an existing server, `--harden` takes an SSH port and optional permanent IPv4 or IPv6 sources. It previews and backs up the current policy before appending missing Warpgate and source allow rules. It preserves accounts, passwords, existing firewall rules, and firewall defaults. Earlier rules can take precedence. Keep the current session open and test a new SSH connection from each intended source after applying. If setup is pending, finish its SSH finalization before hardening. Review other audit findings for manual remediation.

## Add or edit scripts

Edit the Bashly config and command files under `src/<script>/`. Put script-specific functions in its `initialize.sh` and shared functions in `src/lib/`.

To add a script, create a matching source directory with a `bashly.yml` and command file. Set `name` in `bashly.yml` to the desired output filename in `dist/`.

## Generate

From the repository root, regenerate all scripts:

```bash
(
    set -e
    for source in bootstrap warpgate netbird docker node-exporter security-audit; do
        docker run --rm --user "$(id -u):$(id -g)" --volume "$PWD:/app" \
            -e "BASHLY_SOURCE_DIR=src/$source" dannyben/bashly generate --env production
    done
)
```

Each source directory generates its matching script in `dist/`. To build one script, use just that source name in the loop. Commit the generated files with the source changes.
