warpgate_source=46.62.209.94
warpgate_key='ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOxlcrk0KFA5BRfjzspFZ4dq8fJ7eB/LUUZu2n/qEJiM'

read_ssh_sources() {
    local -n result=$1
    local line
    printf 'Additional permanent SSH source IPs or CIDRs (space-separated, Enter for none): ' >&3
    IFS= read -r line <&3 || fail 'Could not read SSH sources.'
    line=$(python3 -c '
import ipaddress
import sys

sources = {}
for value in sys.argv[1].split():
    try:
        if "%" in value:
            raise ValueError()
        network = ipaddress.ip_network(value)
        if network.prefixlen == 0:
            raise ValueError()
        source = network.network_address if network.prefixlen == network.max_prefixlen else network
        sources[str(source)] = None
    except ValueError:
        sys.exit(f"Invalid SSH source: {value}")
print(" ".join(sources))
' "$line") || fail 'Use individual IPv4 or IPv6 addresses or canonical CIDRs narrower than /0.'
    read -r -a result <<< "$line"
}

confirm_firewall_plan() {
    local phase=$1 answer
    printf 'A UFW backup will be saved under %s/ufw-%s-*.\n' "$state_dir" "$phase" >&3
    printf 'Apply the firewall changes shown above? [y/N] ' >&3
    IFS= read -r answer <&3 && [[ ${answer,,} == y || ${answer,,} == yes ]]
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
        $0 == port "/tcp ALLOW IN " source { found = 1 }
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
