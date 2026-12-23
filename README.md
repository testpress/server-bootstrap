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

## After bootstrap

Run the server security audit after bootstrap and any additional service setup. On an existing Ubuntu server, run it on its own whenever you need a fresh audit. From a local checkout:

```bash
sudo bash dist/security-audit.sh
```

The command installs Lynis from Ubuntu's package repository if needed and saves the report to `/var/log/lynis-report.dat`. Findings are advisory. Installation or audit failures exit with an error.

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
