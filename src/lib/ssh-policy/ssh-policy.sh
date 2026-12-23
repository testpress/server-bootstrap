warpgate_source=46.62.209.94
warpgate_key='ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOxlcrk0KFA5BRfjzspFZ4dq8fJ7eB/LUUZu2n/qEJiM'

normalize_source_list() {
    python3 - "$1" "$2" <<'PY'
import ipaddress, sys
allow_any = sys.argv[1] == 'allow-any'
allow_all = False
sources = {}
for value in sys.argv[2].split():
    if allow_any and value.lower() in {'any', 'all', '0.0.0.0/0', '::/0'}:
        allow_all = True
        continue
    try:
        if '%' in value:
            raise ValueError()
        network = ipaddress.ip_network(value)
        if not allow_any and network.prefixlen == 0:
            raise ValueError()
        source = network.network_address if network.prefixlen == network.max_prefixlen else network
        sources[str(source)] = None
    except ValueError:
        sys.exit(f'Invalid source: {value}')
if allow_all:
    print('0.0.0.0/0 ::/0')
else:
    print(' '.join(sources))
PY
}

read_ssh_sources() {
    local -n result=$1
    local line normalized source
    local -A seen=()
    result=()
    printf '\nExtra permanent SSH source IPs or CIDRs (optional, e.g. office or VPN IP):\n' >&3
    printf '  Examples: 203.0.113.10  198.51.100.0/24  2001:db8::1\n' >&3
    printf '  Enter one per line (space-separated also works). Press Enter on a blank line when done.\n' >&3
    while :; do
        printf 'SSH source IP/CIDR (Enter when done): ' >&3
        IFS= read -r line <&3 || fail 'Could not read SSH sources.'
        [[ -z ${line//[[:space:]]/} ]] && break
        if ! normalized=$(normalize_source_list no-any "$line" 2>/dev/null); then
            warn 'Invalid source. Use an IPv4/IPv6 address or canonical CIDR narrower than /0 (or press Enter when done).' >&3
            continue
        fi
        for source in $normalized; do
            if [[ -n ${seen[$source]:-} ]]; then
                printf '  Already added: %s\n' "$source" >&3
            else
                seen[$source]=1
                result+=("$source")
                printf '  Added: %s\n' "$source" >&3
            fi
        done
    done
}

confirm_firewall_plan() {
    local phase=$1 answer
    printf '\nBackup location: %s/ufw-%s-*\n' "$state_dir" "$phase" >&3
    printf 'Apply these firewall changes? [y/N] ' >&3
    IFS= read -r answer <&3 && [[ ${answer,,} == y || ${answer,,} == yes ]]
}

show_listener_inventory() {
    local proto flags docker_ports
    header 'Current network listeners' >&3
    if command -v ss >/dev/null; then
        for proto in tcp udp; do
            flags='-H -lntp'
            [[ $proto == udp ]] && flags='-H -lnup'
            printf '%s listeners:\n' "${proto^^}" >&3
            ss $flags 2>/dev/null | awk -v proto="$proto" '
                /^[[:space:]]*(State|Netid)/ { next }
                NF >= 5 {
                    proc="-"
                    if (match($0, /users:\(\("[^"]+"/)) {
                        proc=substr($0, RSTART+9, RLENGTH-10)
                    }
                    local=$4
                    sub(/%[^:]*/, "", local)
                    pos=match(local, /:[0-9]+$/)
                    if (pos == 0) next
                    addr=substr(local, 1, pos-1)
                    port=substr(local, pos+1)
                    gsub(/^\[|\]$/, "", addr)
                    scope="specific"
                    if (addr == "0.0.0.0" || addr == "::" || addr == "*") scope="all-interfaces"
                    else if (addr ~ /^127\./ || addr == "::1") scope="loopback"
                    printf "  %-5s %-6s %-25s %-14s %s\n", proto, port, local, scope, proc
                }' >&3 || true
        done
    else
        printf '  (ss not available)\n' >&3
    fi
    printf '\nDocker-published ports (Docker can bypass UFW for published ports):\n' >&3
    if command -v docker >/dev/null && docker info >/dev/null 2>&1; then
        docker_ports=$(docker ps --format '{{.Names}}\t{{.Ports}}' 2>/dev/null | awk -F'\t' '
            NF==2 && $2 != "" {
                n=split($2, parts, ", ")
                for(i=1;i<=n;i++) {
                    p=parts[i]
                    if (index(p, "->") == 0) continue
                    split(p, sides, "->")
                    proto=sides[2]
                    sub(/\//, " ", proto)
                    split(proto, pp, " ")
                    bind=sides[1]
                    sub(/:([0-9]+)$/, "", bind)
                    if (bind == "") bind="0.0.0.0"
                    printf "  %-5s %-6s %-25s %s\n", pp[2], pp[1], bind, $1
                }
            }') || true
        if [[ -n $docker_ports ]]; then
            printf '%s\n' "$docker_ports" >&3
        else
            printf '  (none)\n' >&3
        fi
    else
        printf '  (none detected / Docker unavailable)\n' >&3
    fi
}

read_service_allow_rules() {
    local -n rules_ref=$1
    local selection token proto port source_spec normalized source key
    local -A seen=()
    rules_ref=()
    printf '\nExtra services/ports to allow through UFW (optional):\n' >&3
    printf '  Loopback ports are local-only; only add non-loopback ports you need reachable externally.\n' >&3
    printf '  Enter one port/proto per line (e.g. 8080/tcp or 53/udp; defaults to tcp). Press Enter on a blank line when done.\n' >&3
    printf '  After each port, you will be asked for allowed source IPs/CIDRs (or "any").\n' >&3
    while :; do
        printf 'Port/proto (Enter when done): ' >&3
        IFS= read -r selection <&3 || fail 'Could not read service selection.'
        [[ -z ${selection//[[:space:]]/} ]] && break
        selection=${selection//,/ }
        for token in $selection; do
            proto=tcp
            port=$token
            if [[ $token == */* ]]; then
                if [[ ${token%%/*} =~ ^[0-9]+$ ]]; then
                    port=${token%%/*}
                    proto=${token#*/}
                else
                    proto=${token%%/*}
                    port=${token#*/}
                fi
            fi
            proto=${proto,,}
            if [[ $proto != tcp && $proto != udp ]] || ! valid_port "$port"; then
                warn "Invalid port/proto: $token (use e.g. 8080/tcp or 53/udp)." >&3
                continue
            fi
            printf '  Allowed sources for %s/%s (one IP/CIDR per line, or "any" for open access; Enter when done):\n' "$proto" "$port" >&3
            local -a port_sources=()
            while :; do
                printf '  Source for %s/%s (Enter when done): ' "$proto" "$port" >&3
                IFS= read -r source_spec <&3 || fail 'Could not read allowed sources.'
                [[ -z ${source_spec//[[:space:]]/} ]] && break
                if ! normalized=$(normalize_source_list allow-any "$source_spec" 2>/dev/null); then
                    warn "Invalid source for ${proto}/${port}. Use an IP/CIDR or \"any\" (or press Enter when done)." >&3
                    continue
                fi
                for source in $normalized; do
                    port_sources+=("$source")
                done
                if [[ $normalized == '0.0.0.0/0 ::/0' ]]; then
                    printf '    Added: %s/%s from any (0.0.0.0/0 and ::/0)\n' "$proto" "$port" >&3
                    break
                fi
                printf '    Added: %s\n' "$normalized" >&3
            done
            if (( ${#port_sources[@]} == 0 )); then
                printf '  Skipped %s/%s (no sources entered).\n' "$proto" "$port" >&3
                continue
            fi
            normalized=$(normalize_source_list allow-any "${port_sources[*]}") || continue
            for source in $normalized; do
                key="$proto|$port|$source"
                if [[ -z ${seen[$key]:-} ]]; then
                    seen[$key]=1
                    rules_ref+=("$key")
                fi
            done
        done
    done
}

require_ufw_ownership() {
    if systemctl is-active --quiet nftables.service || systemctl is-enabled --quiet nftables.service; then
        fail 'Standalone nftables is active or enabled. Review firewall ownership first.'
    fi
}

ufw_has_ssh_allow() {
    local rules=$1 source=$2 port=$3
    awk -v source="$source" -v port="$port" '
        { sub(/ #.*/, ""); $1 = $1 }
        $0 == port "/tcp ALLOW " source || $0 == port "/tcp ALLOW IN " source { found = 1 }
        END { exit !found }
    ' <<< "$rules"
}

harden_ssh() {
    local port answer rules source
    local -a sources missing=()
    [[ ! -e $state_dir/pending ]] || fail 'Finish pending SSH setup before adding permanent firewall rules.'
    open_terminal
    require_ufw_ownership
    command -v ufw >/dev/null || fail 'Hardening requires an existing active UFW policy.'
    rules=$(LC_ALL=C ufw status) || fail 'Could not read UFW rules.'
    grep -Fxq 'Status: active' <<< "$rules" || fail 'Hardening requires an existing active UFW policy.'
    printf 'SSH port [22]: ' >&3
    IFS= read -r answer <&3 || fail 'Could not read the SSH port.'
    port=${answer:-22}
    valid_port "$port" || fail 'Invalid SSH port.'
    harden_ssh_port=$port
    read_ssh_sources sources
    for source in "$warpgate_source" "${sources[@]}"; do
        if [[ $source == *:* ]]; then
            grep -Fxq 'IPV6=yes' /etc/default/ufw || fail 'Enable IPv6 handling in UFW before adding IPv6 sources.'
        fi
        if ! ufw_has_ssh_allow "$rules" "$source" "$port" && [[ " ${missing[*]} " != *" $source "* ]]; then
            missing+=("$source")
        fi
    done
    if (( ${#missing[@]} == 0 )); then
        info 'The requested SSH allow rules already exist.'
        return
    fi

    header 'Planned firewall changes' >&3
    for source in "${missing[@]}"; do
        printf 'Append: allow TCP %s from %s\n' "$port" "$source" >&3
    done
    printf 'Existing rules and defaults will stay in place. Earlier rules can take precedence.\n' >&3
    confirm_firewall_plan before-harden || fail 'Firewall changes declined.'
    backup_ufw before-harden
    for source in "${missing[@]}"; do
        apply_ufw allow from "$source" to any port "$port" proto tcp comment server-bootstrap-ssh-allow
    done
    printf 'Keep this session open and verify SSH from Warpgate and any newly allowed source in a separate session.\n'
}
