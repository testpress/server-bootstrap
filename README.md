| Command | Description |
| --- | --- |
| `curl -fsSL https://raw.githubusercontent.com/testpress/server-bootstrap/main/dist/bootstrap.sh \| bash -s -- --setup` | Onboard an Ubuntu server interactively. Prompts: keep existing `ubuntu` sudo account (or create one, default no); list TCP/UDP listeners and Docker-published ports; choose services/ports and allowed source IPs/CIDRs (or `any` for unrestricted); confirm the complete UFW plan (default no) before backing up and applying rules. |
| `curl -fsSL https://raw.githubusercontent.com/testpress/server-bootstrap/main/dist/bootstrap.sh \| sudo bash -s -- --status` | Show completed bootstrap steps. |
| `curl -fsSL https://raw.githubusercontent.com/testpress/server-bootstrap/main/dist/bootstrap.sh \| bash -s -- --finalize-ssh` | From a fresh Warpgate session, ask before removing the bootstrap-owned temporary SSH allow rule (default no). |
| `curl -fsSL https://raw.githubusercontent.com/testpress/server-bootstrap/main/dist/bootstrap.sh \| sudo bash -s -- --audit` | Run the server security audit (installs missing Lynis and Docker Bench scanners automatically). |
| `curl -fsSL https://raw.githubusercontent.com/testpress/server-bootstrap/main/dist/bootstrap.sh \| sudo bash -s -- --harden` | Preview/confirm missing SSH allow rules and mapped Lynis remediations for an active UFW policy. |
| `curl -fsSL https://raw.githubusercontent.com/testpress/server-bootstrap/main/dist/warpgate.sh \| bash` | Set up Warpgate for an existing `ubuntu` sudo user. |
| `curl -fsSL https://raw.githubusercontent.com/testpress/server-bootstrap/main/dist/docker.sh \| sudo bash` | Install Docker. |
| `curl -fsSL https://raw.githubusercontent.com/testpress/server-bootstrap/main/dist/node-exporter.sh \| sudo bash` | Set up Node Exporter. |
| `curl -fsSL https://raw.githubusercontent.com/testpress/server-bootstrap/main/dist/netbird.sh \| sudo bash` | Set up NetBird. |
| `curl -fsSL https://raw.githubusercontent.com/testpress/server-bootstrap/main/dist/security-audit.sh \| sudo bash` | Run a standalone server security audit (installs missing Lynis and Docker Bench scanners automatically; `--prometheus` stays read-only). |
