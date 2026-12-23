```bash
curl -fsSL https://raw.githubusercontent.com/testpress/server-bootstrap/main/dist/bootstrap.sh | bash -s -- --setup
```

```bash
curl -fsSL https://raw.githubusercontent.com/testpress/server-bootstrap/main/dist/bootstrap.sh | sudo bash -s -- --status
```

```bash
curl -fsSL https://raw.githubusercontent.com/testpress/server-bootstrap/main/dist/bootstrap.sh | bash -s -- --finalize-ssh
```

```bash
curl -fsSL https://raw.githubusercontent.com/testpress/server-bootstrap/main/dist/warpgate.sh | bash
```

```bash
curl -fsSL https://raw.githubusercontent.com/testpress/server-bootstrap/main/dist/docker.sh | sudo bash
```

```bash
curl -fsSL https://raw.githubusercontent.com/testpress/server-bootstrap/main/dist/node-exporter.sh | sudo bash
```

```bash
curl -fsSL https://raw.githubusercontent.com/testpress/server-bootstrap/main/dist/netbird.sh | sudo bash
```

```bash
sudo bash dist/netbird.sh --rollback-dns
```

```bash
sudo apt-get install lynis
```

```bash
curl -fsSL https://raw.githubusercontent.com/testpress/server-bootstrap/main/dist/security-audit.sh | sudo bash
```

```bash
sudo bash dist/bootstrap.sh --audit
```

```bash
sudo bash dist/security-audit.sh --prometheus --ssh-port 22 > security-audit.prom
```

```bash
sudo bash dist/bootstrap.sh --harden
```

```bash
(
    set -e
    for source in bootstrap warpgate netbird docker node-exporter security-audit; do
        docker run --rm --user "$(id -u):$(id -g)" --volume "$PWD:/app" \
            -e "BASHLY_SOURCE_DIR=src/$source" dannyben/bashly generate --env production
    done
)
```

```bash
for script in dist/*.sh; do bash -n "$script" && bash "$script" --help >/dev/null || exit; done
```

```bash
for test in tests/*.sh; do bash "$test" || exit; done
```
