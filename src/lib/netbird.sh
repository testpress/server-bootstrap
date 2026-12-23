is_testpress_netbird_management() {
    case $1 in
        https://netbird.testpress.in|https://netbird.testpress.in:443|https://netbird.testpress.in/|https://netbird.testpress.in:443/) return 0 ;;
        *) return 1 ;;
    esac
}

netbird_command() {
    # NetBird uses SUDO_USER to select a user profile. Run as the root service identity.
    timeout 45s env -i PATH="$PATH" HOME=/root netbird "$@"
}

install_netbird() (
    if command -v netbird >/dev/null; then
        info 'NetBird is already installed.'
        exit 0
    fi

    info 'Downloading the official NetBird installer…'

    local installer
    installer=$(mktemp) || fail 'Could not create a temporary NetBird installer.'
    trap 'rm -f -- "$installer"' EXIT
    curl -fsSL --proto '=https' --proto-redir '=https' --max-time 120 \
        https://pkgs.netbird.io/install.sh -o "$installer" ||
        fail 'Could not download the official NetBird installer.'
    info 'Installing NetBird…'
    SKIP_UI_APP=true sh "$installer" || fail 'NetBird installation failed.'
    command -v netbird >/dev/null || fail 'The installer did not install the NetBird CLI.'
)

netbird_profile_settings() {
    python3 - "${NETBIRD_CONFIG_DIR:-/var/lib/netbird}" <<'PY'
import json
import pathlib
import re
import sys

directory = pathlib.Path(sys.argv[1])
try:
    active = json.loads((directory / "active_profile.json").read_text())
    if active["name"] != "default":
        sys.exit("NetBird is using a non-default profile. Review it before running setup.")
    settings = json.loads((directory / "default.json").read_text())
    url = settings.get("ManagementURL") or {}
    management = f"{url['Scheme']}://{url['Host']}" if url else ""
    interface = settings.get("WgIface") or "wt0"
    if not re.fullmatch(r"[A-Za-z0-9_][A-Za-z0-9_.-]{0,14}", interface):
        sys.exit("Could not identify the NetBird interface.")
    owners = settings.get("Owners") or []
    if owners not in ([], ["uid:0"]):
        sys.exit("The active NetBird profile belongs to another user. Review ownership first.")
    required = {
        "DisableClientRoutes": True,
        "DisableServerRoutes": True,
        "DisableDNS": False,
        "DisableFirewall": False,
        "DisableAutoConnect": False,
        "ServerSSHAllowed": False,
    }
    print(management)
    print(interface)
    print(owners[0] if owners else "unowned")
    other = {key: value for key, value in required.items() if key != "DisableFirewall"}
    if all(settings.get(key) is value for key, value in required.items()):
        print("ready")
    elif (
        all(settings.get(key) is value for key, value in other.items())
        and settings.get("DisableFirewall") is True
    ):
        print("firewall-disabled")
    else:
        print("different")
except (OSError, ValueError, KeyError, TypeError):
    sys.exit("Could not read the NetBird service profile from /var/lib/netbird.")
PY
}

netbird_status() {
    netbird_command status --json | python3 -c '
import ipaddress, json, re, sys

try:
    status = json.load(sys.stdin)
    if not isinstance(status, dict):
        sys.exit("Expected a NetBird status object.")
except ValueError:
    sys.exit("NetBird status did not contain valid JSON.")
management = status.get("management") or {}
signal = status.get("signal") or {}
address = status.get("netbirdIp") or status.get("netbirdIpv6") or ""
ready = False
if address:
    try:
        ready = not ipaddress.ip_interface(address).ip.is_unspecified
    except ValueError:
        pass
print(status.get("daemonStatus") or "Unknown")
print(management.get("url") or "")
print(address if ready and management.get("connected") and signal.get("connected") else "")
print("ssh-enabled" if (status.get("sshServer") or {}).get("enabled") else "ssh-disabled")
peers = (status.get("peers") or {}).get("details") or []
seen = set()
for peer in sorted(peers, key=lambda peer: peer.get("status") != "Connected"):
    name = (peer.get("fqdn") or "").lower().rstrip(".")
    if name not in seen and re.fullmatch(r"(?:[a-z0-9][a-z0-9-]*\.)+netbird\.selfhosted", name):
        seen.add(name)
        print(name)
'
}

netbird_resolver_target() {
    local resolv_conf=${NETBIRD_RESOLV_CONF:-/etc/resolv.conf}
    [[ -L $resolv_conf ]] && readlink -f -- "$resolv_conf"
}

netbird_stub_listening() {
    # Read all socket rows so finding the stub does not break the pipe.
    ss -Hlnu 'sport = :53' | awk '
        NF >= 2 && ($(NF - 1) == "127.0.0.53:53" || $(NF - 1) == "127.0.0.53%lo:53") { found = 1 }
        END { exit !found }
    '
}

netbird_resolved_dropin() {
    printf '%s\n' /etc/systemd/resolved.conf.d/99-server-bootstrap-netbird.conf
}

netbird_resolv_conf_nameservers() {
    awk '$1 == "nameserver" {
        server = $2
        sub(/%.*$/, "", server)
        if (server != "" && server != "127.0.0.53" && server != "127.0.0.1" && server != "::1")
            print server
    }' "${NETBIRD_RESOLV_CONF:-/etc/resolv.conf}"
}

netbird_ensure_resolved_upstreams() {
    local interface=$1 upstream dropin
    local -a nameservers=()
    upstream=$(netbird_upstream_dns "$interface") || return 1
    [[ -z $upstream ]] || return 0

    mapfile -t nameservers < <(netbird_resolv_conf_nameservers)
    (( ${#nameservers[@]} > 0 )) || return 1

    netbird_save_resolver_backup || return 1

    dropin=$(netbird_resolved_dropin)
    install -d -- /etc/systemd/resolved.conf.d || return 1
    if [[ ! -f $dropin && ! -e $state_dir/netbird-resolved-dns.conf ]]; then
        : >"$state_dir/netbird-resolved-dns-created" || return 1
    fi
    {
        printf '%s\n' '# Managed by server-bootstrap for NetBird setup.' '[Resolve]'
        printf 'DNS=%s\n' "${nameservers[*]}"
    } >"$dropin" || return 1
    systemctl restart systemd-resolved.service || return 1
    netbird_stub_listening || return 1
}

set_netbird_resolver_link() (
    local target=$1 directory
    directory=$(mktemp -d /etc/.server-bootstrap-dns.XXXXXX) || exit 1
    trap 'rm -rf -- "$directory"' EXIT
    ln -s -- "$target" "$directory/resolv.conf" &&
        mv -Tf -- "$directory/resolv.conf" /etc/resolv.conf
)

netbird_save_resolver_backup() {
    local dropin
    [[ -e $state_dir/netbird-resolv.conf || -L $state_dir/netbird-resolv.conf ]] && return 0
    dropin=$(netbird_resolved_dropin)
    if [[ -f $dropin ]]; then
        cp -a -- "$dropin" "$state_dir/netbird-resolved-dns.conf" || return 1
    fi
    cp -a -- /etc/resolv.conf "$state_dir/netbird-resolv.conf"
}

restore_netbird_resolver() {
    local backup=$state_dir/netbird-resolv.conf dropin_backup=$state_dir/netbird-resolved-dns.conf
    local target
    if [[ ! -e $backup && ! -L $backup && ! -e $dropin_backup && ! -f $state_dir/netbird-resolved-dns-created ]]; then
        info 'No resolver change was saved by NetBird setup.'
        return
    fi

    info 'Checking the current resolver configuration…'
    if [[ -L $backup ]]; then
        target=$(netbird_resolver_target) || fail 'The current resolver is no longer managed by this script.'
        case $target in
            /run/systemd/resolve/stub-resolv.conf)
                target=$(readlink -- "$backup") || fail 'Could not read the saved resolver link.'
                set_netbird_resolver_link "$target" || fail "Could not restore the resolver link from $backup."
                ;;
            /run/systemd/resolve/resolv.conf) ;;
            *) fail "The resolver link changed outside setup. Review $backup before restoring it." ;;
        esac
        rm -- "$backup" || fail "Could not remove the saved resolver backup at $backup."
    elif [[ -f $backup ]]; then
        if [[ -L /etc/resolv.conf ]]; then
            [[ $(netbird_resolver_target) == /run/systemd/resolve/stub-resolv.conf ]] ||
                fail "The resolver link changed outside setup. Review $backup before restoring it."
            rm -f -- /etc/resolv.conf || fail "Could not restore the resolver configuration from $backup."
        elif ! cmp -s -- "$backup" /etc/resolv.conf; then
            fail "The resolver changed outside setup. Review $backup before restoring it."
        fi
        cp -a -- "$backup" /etc/resolv.conf || fail "Could not restore the resolver configuration from $backup."
        rm -- "$backup" || fail "Could not remove the saved resolver backup at $backup."
    elif [[ -e $backup ]]; then
        fail "The saved resolver backup at $backup is not a supported type."
    fi
    if [[ -e $dropin_backup ]]; then
        cp -a -- "$dropin_backup" "$(netbird_resolved_dropin)" || fail "Could not restore the saved systemd-resolved DNS configuration."
        rm -- "$dropin_backup" || fail "Could not remove the saved systemd-resolved DNS configuration."
        systemctl restart systemd-resolved.service || fail 'Could not restart systemd-resolved after restoring DNS configuration.'
    elif [[ -f $state_dir/netbird-resolved-dns-created ]]; then
        rm -f -- "$(netbird_resolved_dropin)" || fail 'Could not remove the systemd-resolved DNS configuration created by setup.'
        rm -- "$state_dir/netbird-resolved-dns-created" || fail 'Could not remove the saved systemd-resolved DNS marker.'
        systemctl restart systemd-resolved.service || fail 'Could not restart systemd-resolved after removing DNS configuration.'
    fi
    success 'Restored the original resolver configuration.'
}

netbird_upstream_dns() {
    local interface=$1
    LC_ALL=C resolvectl dns | awk -v link="($interface):" '
        $0 ~ /^(Global:|Link )/ && index($0, link) == 0 {
            sub(/^[^:]+:[[:space:]]*/, "")
            if (length($0)) print
        }
    '
}

netbird_default_routes() {
    ip -4 -o route show table all default &&
        ip -6 -o route show table all default | sed -E 's/ expires [^ ]+//g'
}

netbird_reverse_zones() {
    local interface=$1
    ip -o addr show dev "$interface" | python3 -c '
import ipaddress, sys

zones = set()
for line in sys.stdin:
    fields = line.split()
    for index, field in enumerate(fields[:-1]):
        if field not in ("inet", "inet6"):
            continue
        try:
            network = ipaddress.ip_network(fields[index + 1], strict=False)
        except ValueError:
            continue
        if network.is_link_local or network.is_loopback or network.is_unspecified:
            continue
        if network.version == 4:
            labels = (network.prefixlen + 7) // 8
            if labels:
                octets = str(network.network_address).split(".")[:labels]
                zones.add(".".join(reversed(octets)) + ".in-addr.arpa")
        else:
            nibbles = (network.prefixlen + 3) // 4
            if nibbles:
                digits = network.network_address.exploded.replace(":", "")[:nibbles]
                zones.add(".".join(reversed(digits)) + ".ip6.arpa")
print("\n".join(sorted(zones)))
'
}

netbird_dns_is_scoped() {
    local interface=$1 domains default_route servers zones domain
    local -a names=()
    local -A allowed=([netbird.selfhosted]=1)
    domains=$(LC_ALL=C resolvectl domain "$interface") &&
        default_route=$(LC_ALL=C resolvectl default-route "$interface") &&
        servers=$(LC_ALL=C resolvectl dns "$interface") || return 1
    [[ ${default_route##*: } != yes ]] || return 2
    [[ ${default_route##*: } == no && ${servers#*:} =~ [^[:space:]] ]] || return 1
    read -r -a names <<< "${domains#*:}"
    (( ${#names[@]} > 0 )) || return 1
    zones=$(netbird_reverse_zones "$interface") || return 1
    while IFS= read -r domain; do
        if [[ -n $domain ]]; then
            allowed["$domain"]=1
        fi
    done <<< "$zones"
    for domain in "${names[@]}"; do
        domain=${domain#\~}
        domain=${domain%.}
        [[ -n $domain && -n ${allowed["$domain"]:-} ]] || return 2
    done
}

enroll_netbird() (
    local key
    set +x
    ulimit -c 0
    open_terminal
    printf 'One-time NetBird setup key: ' >&3
    if ! IFS= read -rs key <&3; then
        printf '\n' >&3
        fail 'Could not read the NetBird setup key.'
    fi
    printf '\n' >&3
    [[ -n $key ]] || fail 'The NetBird setup key cannot be empty.'

    info 'Registering this server with Testpress NetBird…'
    # The file argument refers to an anonymous pipe. Keep the key out of argv and logs.
    netbird_command up "$@" --setup-key-file <(printf '%s\n' "$key") >/dev/null 2>&1 ||
        fail 'NetBird registration failed. Check the setup key and management server, then retry.'
)

verify_netbird_peer_dns() {
    local interface=$1 peer
    shift
    (( $# > 0 )) || fail 'NetBird did not list any peers under netbird.selfhosted. Check peer access and rerun setup.'
    for peer in "$@"; do
        info "Checking private DNS for $peer…"
        if timeout 8s resolvectl --cache=no --protocol=dns --interface="$interface" query "$peer" >/dev/null 2>&1; then
            success "Private DNS resolves $peer."
            return
        fi
    done
    fail 'Private DNS could not be verified. Check DNS and access for the discovered NetBird peers, then rerun setup.'
}

netbird_setup() (
    local target upstream current_upstream routes current_routes profile status interface owner stage
    local original_link_changed=0 connection_started=0 enable_firewall=0 dns_verified=0
    local -a settings connection up_options
    local management=https://netbird.testpress.in
    local public_domain=example.com
    local enrollment_marker=$state_dir/netbird-registered
    export LC_ALL=C

    header 'NetBird setup'
    info 'Checking systemd-resolved and existing public DNS…'
    command -v python3 >/dev/null || fail 'Python 3 is required to read NetBird status.'
    systemctl is-active --quiet systemd-resolved.service &&
        systemctl is-enabled --quiet systemd-resolved.service ||
        fail 'Enable systemd-resolved and confirm the host DNS configuration before running NetBird setup.'
    resolvectl --cache=no --help >/dev/null 2>&1 ||
        fail 'The resolver must support uncached DNS checks (systemd 248 or later).'

    local resolv_conf=${NETBIRD_RESOLV_CONF:-/etc/resolv.conf}
    if [[ -L $resolv_conf ]]; then
        target=$(netbird_resolver_target) ||
            fail 'Expected /etc/resolv.conf to be a systemd-resolved symlink or a regular resolv.conf file.'
        case $target in
            /run/systemd/resolve/stub-resolv.conf|/run/systemd/resolve/resolv.conf) ;;
            *) fail 'The host uses a different resolver. Migrate its upstream DNS to systemd-resolved before running setup.' ;;
        esac
    elif [[ -f $resolv_conf ]]; then
        target=$resolv_conf
    else
        fail 'Expected /etc/resolv.conf to be a systemd-resolved symlink or a regular resolv.conf file.'
    fi
    [[ -r /run/systemd/resolve/stub-resolv.conf ]] && netbird_stub_listening ||
        fail 'The systemd-resolved DNS stub is not listening.'
    timeout 10s getent ahosts "$public_domain" >/dev/null ||
        fail 'Public DNS must be working before NetBird setup.'

    install_netbird || fail 'NetBird installation did not complete.'
    systemctl is-active --quiet netbird.service ||
        fail 'NetBird service is not running. Review its configuration before starting it.'
    info 'Checking the local NetBird service and profile…'
    profile=$(netbird_profile_settings) || fail 'Could not verify the default NetBird service profile.'
    mapfile -t settings <<< "$profile"
    interface=${settings[1]}
    owner=${settings[2]}
    upstream=$(netbird_upstream_dns "$interface") || fail 'Could not inspect existing upstream DNS.'
    if [[ -z $upstream && $target != /run/systemd/resolve/stub-resolv.conf ]]; then
        netbird_save_resolver_backup "" ||
            fail 'Could not save the original resolver configuration.'
        original_link_changed=1
        netbird_ensure_resolved_upstreams "$interface" ||
            fail 'No DNS upstream independent of NetBird was found and existing DNS servers could not be preserved.'
        upstream=$(netbird_upstream_dns "$interface") || fail 'Could not inspect existing upstream DNS.'
    fi
    [[ -n $upstream ]] || fail 'No DNS upstream independent of NetBird was found.'
    routes=$(netbird_default_routes) || fail 'Could not record the current default routes.'

    status=$(netbird_status) || fail 'Could not read NetBird daemon status.'
    mapfile -t connection <<< "$status"
    stage=${connection[0]}
    if ! is_testpress_netbird_management "${settings[0]}"; then
        case ${settings[0]} in
            ''|https://api.netbird.io|https://api.netbird.io:443)
                [[ $stage == NeedsLogin && -z ${connection[2]} ]] ||
                    fail 'NetBird is configured for another management server. The existing connection was preserved.'
                ;;
            *) fail 'NetBird is configured for another management server. The existing connection was preserved.' ;;
        esac
    fi

    case $stage in
        Connected)
            if [[ ${settings[3]} == firewall-disabled && ${connection[3]} == ssh-disabled ]]; then
                enable_firewall=1
            else
                [[ ${settings[3]} == ready && ${connection[3]} == ssh-disabled ]] ||
                    fail 'The connected profile has different settings. Apply the requested flags during a maintenance window.'
            fi
            [[ $target == /run/systemd/resolve/stub-resolv.conf ]] && netbird_dns_is_scoped "$interface" ||
                fail 'The connected profile does not have safe split DNS. Review its DNS policy during a maintenance window.'
            ;;
        NeedsLogin)
            [[ ! -e $enrollment_marker ]] ||
                fail 'This server was already enrolled. Review the existing peer before re-registering.'
            ;;
        Idle) ;;
        *) fail "NetBird is in state $stage. Resolve the existing connection or login issue before retrying." ;;
    esac

    trap '
        result=$?
        if (( result != 0 && dns_verified == 0 )); then
            if (( connection_started )); then
                netbird_command down >/dev/null 2>&1 ||
                    warn "Could not disconnect the session started by setup. Check NetBird DNS policy."
                systemctl disable netbird.service >/dev/null 2>&1 ||
                    warn "Could not suspend NetBird startup after failed setup."
            fi
            if (( original_link_changed )); then
                restore_netbird_resolver
            fi
        fi
        exit "$result"
    ' EXIT
    trap 'exit 129' HUP
    trap 'exit 130' INT
    trap 'exit 143' TERM

    if [[ $target != /run/systemd/resolve/stub-resolv.conf ]]; then
        netbird_save_resolver_backup "$upstream" ||
            fail 'Could not save the original resolver configuration.'
        original_link_changed=1
        info 'Switching to the systemd-resolved stub…'
        set_netbird_resolver_link /run/systemd/resolve/stub-resolv.conf || fail 'Could not select the resolver stub.'
        netbird_stub_listening || fail 'The systemd-resolved DNS stub is not listening.'
        timeout 10s getent ahosts "$public_domain" >/dev/null ||
            fail 'Public DNS stopped resolving after switching to the systemd-resolved stub.'
    fi

    if [[ $owner == unowned ]]; then
        info 'Assigning the NetBird profile to root…'
        netbird_command profile claim default --owner uid:0 >/dev/null ||
            fail 'Could not assign the unattended NetBird profile to root.'
    fi
    up_options=(--management-url "$management" --disable-dns=false --disable-client-routes
        --disable-server-routes --allow-server-ssh=false --disable-firewall=false --disable-auto-connect=false --no-browser)
    case $stage in
        NeedsLogin)
            connection_started=1
            enroll_netbird "${up_options[@]}" || exit 1
            info 'NetBird enrollment completed.'
            touch -- "$enrollment_marker" || fail 'Could not record that this peer was enrolled.'
            ;;
        Idle)
            connection_started=1
            info 'Reconnecting the existing NetBird profile…'
            netbird_command up "${up_options[@]}" >/dev/null 2>&1 ||
                fail 'Could not reconnect the existing profile. No new setup key was requested.'
            ;;
        Connected)
            if (( enable_firewall )); then
                info 'Reconnecting NetBird to enable its firewall…'
                # netbird up ignores flag changes while already connected.
                netbird_command down >/dev/null 2>&1 ||
                    fail 'Could not disconnect the existing NetBird profile to enable its firewall.'
                connection_started=1
                netbird_command up "${up_options[@]}" >/dev/null 2>&1 ||
                    fail 'Could not reconnect the existing profile with the NetBird firewall enabled. No new setup key was requested.'
            else
                info 'NetBird is already connected.'
            fi
            ;;
    esac

    info 'Waiting for NetBird Management, Signal, and split DNS…'
    local attempt
    for ((attempt = 1; attempt <= 15; attempt++)); do
        status=$(netbird_status) || fail 'Lost contact with the NetBird daemon.'
        mapfile -t connection <<< "$status"
        if netbird_dns_is_scoped "$interface"; then
            [[ -z ${connection[2]} ]] || break
        elif (( $? == 2 )); then
            fail 'Expected only netbird.selfhosted and NetBird overlay reverse zones on the NetBird DNS link. Check for a primary nameserver or extra zones in NetBird.'
        fi
        if (( attempt == 5 || attempt == 10 )); then
            info 'Still waiting for NetBird connectivity and split DNS…'
        fi
        sleep 2
    done
    [[ ${connection[0]} == Connected && -n ${connection[2]} && ${connection[3]} == ssh-disabled ]] &&
        systemctl is-active --quiet netbird.service ||
        fail 'NetBird is not fully connected with an assigned address and SSH disabled.'
    is_testpress_netbird_management "${connection[1]}" ||
        fail 'The connected management server is not the Testpress instance.'
    netbird_dns_is_scoped "$interface" ||
        fail 'Expected only netbird.selfhosted and NetBird overlay reverse zones on the NetBird DNS link. Check for a primary nameserver or extra zones in NetBird.'
    [[ $(netbird_resolver_target) == /run/systemd/resolve/stub-resolv.conf ]] ||
        fail 'NetBird did not use the systemd-resolved stub.'
    info 'Verifying public DNS, upstream resolvers, and default routes…'
    current_upstream=$(netbird_upstream_dns "$interface") || fail 'Could not recheck existing upstream DNS.'
    [[ $current_upstream == "$upstream" ]] || fail 'The upstream DNS configuration changed during setup.'
    timeout 10s resolvectl --cache=no --protocol=dns query "$public_domain" >/dev/null &&
        timeout 10s getent ahosts "$public_domain" >/dev/null ||
        fail 'Public DNS failed after NetBird setup.'
    profile=$(netbird_profile_settings) || fail 'Could not confirm saved NetBird settings.'
    mapfile -t settings <<< "$profile"
    [[ ${settings[2]} == uid:0 && ${settings[3]} == ready ]] ||
        fail 'The requested NetBird settings were not saved to the root-owned profile.'
    current_routes=$(netbird_default_routes) || fail 'Could not verify the current default routes.'
    [[ $current_routes == "$routes" ]] || fail 'Default routes changed during setup.'
    systemctl enable netbird.service >/dev/null &&
        systemctl is-enabled --quiet netbird.service ||
        fail 'Could not enable NetBird at boot.'
    touch -- "$enrollment_marker" || fail 'Could not record that this peer is enrolled.'
    dns_verified=1

    success "NetBird management and signal connected. Address: ${connection[2]}"
    success 'Public DNS resolves through the existing upstream configuration.'
    verify_netbird_peer_dns "$interface" "${connection[@]:4:5}"
)
