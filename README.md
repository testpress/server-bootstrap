| Command | Description |
| --- | --- |
| `curl -fsSL https://raw.githubusercontent.com/testpress/server-bootstrap/main/dist/bootstrap.sh \| bash -s -- --setup` | Set up a new Ubuntu server. |
| `curl -fsSL https://raw.githubusercontent.com/testpress/server-bootstrap/main/dist/bootstrap.sh \| sudo bash -s -- --status` | Show completed bootstrap steps. |
| `curl -fsSL https://raw.githubusercontent.com/testpress/server-bootstrap/main/dist/bootstrap.sh \| bash -s -- --finalize-ssh` | Finalize SSH access from a fresh Warpgate session. |
| `curl -fsSL https://raw.githubusercontent.com/testpress/server-bootstrap/main/dist/warpgate.sh \| bash` | Set up Warpgate for an existing `ubuntu` sudo user. |
| `curl -fsSL https://raw.githubusercontent.com/testpress/server-bootstrap/main/dist/docker.sh \| sudo bash` | Install Docker. |
| `curl -fsSL https://raw.githubusercontent.com/testpress/server-bootstrap/main/dist/node-exporter.sh \| sudo bash` | Set up Node Exporter. |
| `curl -fsSL https://raw.githubusercontent.com/testpress/server-bootstrap/main/dist/netbird.sh \| sudo bash` | Set up NetBird. |
| `curl -fsSL https://raw.githubusercontent.com/testpress/server-bootstrap/main/dist/security-audit.sh \| sudo bash` | Run a standalone server security audit. |
