node_exporter_firewall_ready() {
    local source=$1
    LC_ALL=C ufw status numbered | awk -v source="$source" '
        /^Status: active$/ { active = 1 }
        /^[[:space:]]*\[[[:space:]]*[0-9]+\]/ {
            sub(/^[[:space:]]*\[[[:space:]]*[0-9]+\][[:space:]]*/, "")
            $1 = $1
            if ($0 ~ /\(v6\)/) {
                if (++ipv6 == 1 && $0 == "9100/tcp (v6) DENY IN Anywhere (v6) # server-bootstrap-node-exporter-deny") deny6 = 1
            } else if (++ipv4 == 1 && $0 == "9100/tcp ALLOW IN " source " # server-bootstrap-node-exporter-allow") allow4 = 1
            else if (ipv4 == 2 && $0 == "9100/tcp DENY IN Anywhere # server-bootstrap-node-exporter-deny") deny4 = 1
        }
        END { exit !(active && allow4 && deny4 && deny6) }
    '
}

node_exporter_setup() (
    local source=65.21.236.56 name=testpress-node-exporter
    local image=quay.io/prometheus/node-exporter:v1.13.1
    local label=com.testpress.server-bootstrap
    local status containers container_id= running= listeners published options metrics attempt
    local -a flags=(--path.rootfs=/host --web.listen-address=0.0.0.0:9100)

    header 'Node Exporter setup'
    info 'Checking required tools and UFW…'
    command -v curl >/dev/null && command -v ss >/dev/null && command -v ufw >/dev/null ||
        fail 'Node Exporter setup requires curl, iproute2, and UFW.'
    status=$(LC_ALL=C ufw status) || fail 'Could not read the current UFW policy.'
    grep -Fxq 'Status: active' <<< "$status" &&
        grep -Fxq 'IPV6=yes' /etc/default/ufw &&
        grep -Fxq 'ENABLED=yes' /etc/ufw/ufw.conf &&
        [[ $(systemctl is-enabled ufw.service 2>/dev/null) == enabled ]] ||
        fail 'Node Exporter requires active, boot-enabled UFW with IPv6 support. Configure the host firewall first.'
    if systemctl is-active --quiet nftables.service || systemctl is-enabled --quiet nftables.service; then
        fail 'Standalone nftables is active or enabled. Review firewall ownership before setting up Node Exporter.'
    fi

    docker_setup || fail 'Node Exporter requires a working local Docker daemon.'
    info 'Checking for an existing Node Exporter container and port conflicts…'
    containers=$(docker_on_host container ls --all --no-trunc --filter "name=^/$name$" --format '{{.ID}}') ||
        fail 'Could not look up the Node Exporter container.'
    if [[ -n $containers ]]; then
        container_id=$containers
        options=$(docker_on_host inspect --type container --format \
            '{{index .Config.Labels "com.testpress.server-bootstrap"}} {{.HostConfig.NetworkMode}} {{.HostConfig.PidMode}} {{.HostConfig.RestartPolicy.Name}} {{.Config.Image}} {{join .Config.Cmd " "}}{{range .Mounts}}{{if eq .Destination "/host"}} {{.Source}} {{.RW}} {{.Propagation}}{{end}}{{end}}' \
            "$container_id") || fail 'Could not inspect the existing Node Exporter container.'
        [[ $options == "node-exporter host host unless-stopped $image ${flags[*]} / false rslave" ]] ||
            fail "Container $name has a different configuration. Review it before running setup."
        running=$(docker_on_host inspect --type container --format '{{.State.Running}}' "$container_id") ||
            fail 'Could not check whether the Node Exporter container is running.'
    fi

    # A Docker-published port can bypass UFW even when there is no host socket.
    published=$(docker_on_host container ls --format '{{.Ports}}') ||
        fail 'Could not inspect Docker port mappings.'
    [[ $published != *':9100->'* ]] ||
        fail 'A Docker container already publishes port 9100. Review that mapping before running setup.'
    if [[ $running != true ]]; then
        listeners=$(ss -H -ltn 'sport = :9100') || fail 'Could not check for existing TCP listeners.'
        [[ -z $listeners ]] || fail 'TCP port 9100 already has a listener. The existing service was left alone.'
    fi

    info 'Checking the UFW rules for TCP 9100…'
    if ! node_exporter_firewall_ready "$source"; then
        info "Backing up UFW and restricting remote TCP 9100 to $source…"
        backup_ufw before-node-exporter || fail 'Could not back up the current UFW policy.'
        # Put the deny in place before granting the monitoring server access.
        apply_ufw prepend deny in proto tcp from any to any port 9100 comment server-bootstrap-node-exporter-deny
        apply_ufw prepend allow in proto tcp from "$source" to any port 9100 comment server-bootstrap-node-exporter-allow
        node_exporter_firewall_ready "$source" ||
            fail 'Could not verify the Node Exporter rules are first in UFW. Review the numbered rules before retrying.'
    else
        info "UFW already restricts remote TCP 9100 to $source."
    fi

    if [[ -z $container_id ]]; then
        if ! docker_on_host image inspect "$image" >/dev/null 2>&1; then
            info "Pulling $image…"
            docker_on_host pull "$image" || fail 'Could not pull the Node Exporter image.'
        fi
        info 'Starting the Node Exporter container…'
        docker_on_host run --detach --name "$name" --label "$label=node-exporter" \
            --network host --pid host --restart unless-stopped --read-only --cap-drop ALL \
            --security-opt no-new-privileges --volume /:/host:ro,rslave "$image" "${flags[@]}" >/dev/null ||
            fail "Could not start Node Exporter. Check docker logs $name for details."
    elif [[ $running != true ]]; then
        info 'Starting the existing Node Exporter container…'
        docker_on_host start "$container_id" >/dev/null || fail "Could not start the existing $name container."
    else
        info 'Node Exporter is already running.'
    fi

    info 'Waiting for Node Exporter metrics on port 9100…'
    for ((attempt = 1; attempt <= 10; attempt++)); do
        if metrics=$(curl --noproxy '*' -fsS --max-time 3 http://127.0.0.1:9100/metrics 2>/dev/null) &&
            grep -q '^node_exporter_build_info{' <<< "$metrics"; then
            success "Node Exporter is serving metrics. UFW allows remote TCP 9100 only from $source."
            return
        fi
        if (( attempt == 5 )); then
            info 'Node Exporter has not served metrics yet. Retrying…'
        fi
        sleep 1
    done
    fail "Node Exporter did not serve metrics. Check docker logs $name for details."
)
