valid_ipv4() {
    local octet
    [[ $1 =~ ^(0|[1-9][0-9]{0,2})\.(0|[1-9][0-9]{0,2})\.(0|[1-9][0-9]{0,2})\.(0|[1-9][0-9]{0,2})$ ]] || return 1
    for octet in ${1//./ }; do
        (( octet <= 255 )) || return 1
    done
}

enroll_warpgate_key() {
    local source=$1 key=$2 entry name password uid gid gecos home shell

    entry=$(getent passwd ubuntu) || fail 'Could not look up the ubuntu account.'
    IFS=: read -r name password uid gid gecos home shell <<< "$entry"
    [[ $name == ubuntu && $home == /* && $home != / && $home != /root && -d $home ]] ||
        fail 'The ubuntu account does not have a valid home directory.'

    runuser -u ubuntu -- bash -eu -c '
        umask 077
        mkdir -p "$3/.ssh"
        chmod 700 "$3/.ssh"
        keys="$3/.ssh/authorized_keys"
        touch "$keys"
        chmod 600 "$keys"
        line="from=\"$1\" $2 warpgate"
        if grep -Fxq -- "$line" "$keys"; then
            exit 0
        fi
        if grep -Fq -- "${2#ssh-ed25519 }" "$keys"; then
            printf "This Warpgate key already exists with different options. Review authorized_keys.\n" >&2
            exit 1
        fi
        printf "\n%s\n" "$line" >> "$keys"
    ' bash "$source" "$key" "$home"
}

print_warpgate_setup() {
    local -a pending
    local target_ip route host_key bits fingerprint comment
    mapfile -t pending < "$state_dir/pending"
    target_ip=${pending[3]:-}
    if ! valid_ipv4 "$target_ip"; then
        route=$(ip -4 route get "${pending[0]}" 2>/dev/null) || route=
        target_ip=$(awk '{for (i=1; i<NF; i++) if ($i=="src") {print $(i+1); exit}}' <<< "$route")
    fi

    success 'Warpgate key installed for ubuntu. UFW is active.'
    header "${1:-Create the Warpgate SSH target}"
    inline_bold '1. Open Warpgate Admin'
    printf '\n   '
    paint 36 'https://access.testpress.in/@warpgate/admin#/config/targets/create/Ssh'
    printf '\n\n'

    inline_bold '2. Enter the target details'
    printf '\n'
    kv_line 'Target name' "$(hostnamectl --static)"
    kv_line 'SSH user' ubuntu
    if valid_ipv4 "$target_ip"; then
        kv_line 'Target IPv4' "$target_ip"
    else
        kv_line 'Target IPv4' 'Enter the address reachable from the bastion'
    fi
    kv_line 'Authentication' 'Warpgate’s own private keys'
    kv_line 'Key' client-ed25519

    host_key=$(ssh-keygen -E sha256 -lf /etc/ssh/ssh_host_ed25519_key.pub) ||
        fail 'Could not read the target host key fingerprint.'
    read -r bits fingerprint comment <<< "$host_key"
    printf '\n'
    inline_bold '3. Check host key'
    printf '\n   Click Trust only if this Ed25519 fingerprint matches:\n   '
    paint '1;33' "$fingerprint"
    printf '\n\n'

    inline_bold '4. Save and grant access'
    printf '\n   Click Update configuration. Have an admin grant the appropriate access role.\n\n'
    info 'If Check host key is unavailable, save with roles unset, then reopen the target.'
    info 'If you lack access, share these details with an admin or target-adder.'
    header 'NEXT: Run finalization from Warpgate'
    printf '%s\n' \
        'Keep this admin session open. Once the target is trusted and access is granted,' \
        'log in from your workstation (replace <your-email> and adjust the target name if needed):' ''
    paint '1;32' "  ssh -p 2222 \"<your-email>:$(hostnamectl --static)@access.testpress.in\""
    printf '\n\nThen run this on the target:\n\n'
    paint '1;32' "  curl -fsSL https://raw.githubusercontent.com/testpress/server-bootstrap/main/${2:-dist/warpgate.sh} | bash -s -- --finalize-ssh"
    printf '\n\nSetup is saved. The temporary SSH rule remains in place until you approve removal.\n'
}

apply_ufw() {
    local output
    if ! output=$(ufw "$@" 2>&1); then
        fail "UFW failed: $output"
    fi
}

backup_ufw() {
    local phase=$1 backup_dir
    backup_dir=$(mktemp -d "$state_dir/ufw-$phase-XXXXXX") || fail 'Could not create UFW backup directory.'
    if ! cp -a -- /etc/ufw "$backup_dir/ufw" ||
        ! cp -a -- /etc/default/ufw "$backup_dir/default.ufw" ||
        ! LC_ALL=C ufw status verbose > "$backup_dir/status.txt" ||
        ! LC_ALL=C ufw show added > "$backup_dir/configured-rules.txt" ||
        ! LC_ALL=C ufw show raw > "$backup_dir/live-rules.txt"; then
        fail "UFW backup failed. Partial backup: $backup_dir"
    fi
    printf 'UFW backup: %s\n' "$backup_dir"
}

valid_port() {
    [[ $1 =~ ^[1-9][0-9]{0,4}$ ]] && (( $1 <= 65535 ))
}

read_setup_connection() {
    local connection=$1 client client_port target port extra
    local -n settings=$2
    IFS=$' \t' read -r client client_port target port extra <<< "$connection"
    if [[ -n $connection ]]; then
        [[ $connection != *$'\n'* && -z $extra ]] &&
            valid_ipv4 "$client" && valid_port "$client_port" &&
            valid_ipv4 "$target" && valid_port "$port" ||
            fail 'Expected an IPv4 SSH session. Use the provisioning console otherwise.'
    else
        printf 'Target SSH port [22]: ' >&3
        IFS= read -r port <&3 || fail 'Could not read SSH port.'
        port=${port:-22}
        valid_port "$port" || fail 'Invalid SSH port.'
        printf 'Temporary setup IPv4 address (Enter for none): ' >&3
        IFS= read -r client <&3 || fail 'Could not read setup source.'
        [[ -z $client ]] || valid_ipv4 "$client" || fail 'Invalid setup IPv4 address.'
    fi
    settings=("$client" "$target" "$port")
}

stage_ssh() {
    local setup_source=$1 target=$2 port=$3
    local bastion=46.62.209.94
    local key='ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOxlcrk0KFA5BRfjzspFZ4dq8fJ7eB/LUUZu2n/qEJiM'
    header "${4:-Warpgate and firewall}" >&3
    [[ $setup_source != "$bastion" ]] || setup_source=

    printf '%s\n' "$key" | ssh-keygen -lf /dev/stdin >/dev/null || fail 'Invalid Warpgate public key.'
    [[ -r /etc/ssh/ssh_host_ed25519_key.pub ]] || fail 'The target SSH host key is missing.'

    command -v ufw >/dev/null || apt-get install -y ufw
    local status rules
    status=$(LC_ALL=C ufw status)
    rules=$(LC_ALL=C ufw show added)
    [[ $status == 'Status: inactive' && ! $rules =~ (^|$'\n')ufw[[:blank:]] ]] ||
        fail 'UFW already has a policy. Review it manually before bootstrapping.'
    grep -qx 'IPV6=yes' /etc/default/ufw ||
        fail 'Enable IPv6 handling in UFW before bootstrapping.'
    if systemctl is-active --quiet nftables.service || systemctl is-enabled --quiet nftables.service; then
        fail 'Standalone nftables is active or enabled. Review firewall ownership first.'
    fi

    enroll_warpgate_key "$bastion" "$key"
    record_step warpgate-key-enrolled
    backup_ufw before-setup
    apply_ufw default deny incoming
    apply_ufw default allow outgoing
    apply_ufw allow from "$bastion" to any port "$port" proto tcp comment server-bootstrap-warpgate
    if [[ -n $setup_source ]]; then
        apply_ufw allow from "$setup_source" to any port "$port" proto tcp comment server-bootstrap-temporary
    fi
    apply_ufw --force enable
    printf '%s\n' "$bastion" "$setup_source" "$port" "$target" > "$state_dir/pending"
    record_step ufw-staged
}

finalize_ssh() {
    local connection=$1 client client_port target target_port
    local setup_source port answer step
    local -a pending
    for step in warpgate-key-enrolled ufw-staged; do
        if [[ ! -f $state_dir/steps.log ]] || ! grep -Fxq -- "$step" "$state_dir/steps.log"; then
            fail "Setup is incomplete (missing $step). Complete Warpgate setup on this server before finalizing."
        fi
    done
    [[ -f $state_dir/pending ]] || fail 'No pending SSH setup. Run Warpgate setup on this server first.'
    mapfile -t pending < "$state_dir/pending"
    setup_source=${pending[1]}
    port=${pending[2]}
    read -r client client_port target target_port <<< "$connection"
    [[ $client == "${pending[0]}" && $target_port == "$port" && ${SUDO_USER:-} == ubuntu ]] ||
        fail 'Run --finalize-ssh as ubuntu from the configured Warpgate source and SSH port.'

    header "${2:-Finalize SSH access}"
    printf 'Verified SSH source: %s (target port %s).\n' "$client" "$port"
    printf 'Keep your original admin session open.\n\n'
    if [[ -n $setup_source ]]; then
        # Older releases scheduled this rollback. Do not race a pending rule restore.
        if systemctl is-active --quiet server-bootstrap-ssh-rollback.timer server-bootstrap-ssh-rollback.service; then
            fail 'Wait for the SSH rollback from the older bootstrap run to finish before retrying.'
        fi
        printf 'Setup temporarily allowed direct SSH from your setup IP %s (TCP port %s).\n' "$setup_source" "$port" >&3
        warn 'Press Enter to remove the temporary SSH rule.' >&3
        printf 'Press Ctrl+C to leave access as it is.\n> ' >&3
        if ! IFS= read -r answer <&3 || [[ -n $answer ]]; then
            fail 'Temporary SSH rule was not removed.'
        fi
        backup_ufw before-finalize
        ufw --force delete allow from "$setup_source" to any port "$port" proto tcp
    else
        printf 'No temporary SSH rule to remove.\n' >&3
    fi
    mv -- "$state_dir/pending" "$state_dir/completed"
    record_step ssh-finalized
    success 'SSH firewall finalization complete.'
    header 'Final firewall rules'
    LC_ALL=C ufw status numbered
}
