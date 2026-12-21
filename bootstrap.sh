#!/usr/bin/env bash
set +x
set -euo pipefail

state_dir=/var/lib/server-bootstrap
setup_steps=(hostname-configured ubuntu-sudo-and-password-configured warpgate-key-enrolled ufw-staged)

fail() {
    { paint '1;31' 'Error:'; printf ' %s\n' "$*"; } >&2
    exit 1
}

open_terminal() {
    { exec 3<>/dev/tty; } 2>/dev/null || fail 'Run this script from an interactive terminal.'
}

paint() {
    # Test the destination after redirection, including prompts written with >&3.
    if [[ -t 1 && -n ${TERM:-} && $TERM != dumb && -z ${NO_COLOR:-} ]]; then
        printf '\033[%sm%s\033[0m' "$1" "$2"
    else
        printf '%s' "$2"
    fi
}

bold() { paint 1 "$1"; }
info() { paint 2 "$1"; printf '\n'; }
success() { paint '1;32' '✔'; printf ' %s\n' "$1"; }
warn() { paint '1;33' "$1"; printf '\n'; }

header() {
    printf '\n'
    paint '1;36' "━━━ $1 ━━━"
    printf '\n\n'
}

kv_line() {
    local label
    printf -v label '%-17s' "$1:"
    printf '   '
    paint 2 "$label"
    bold "$2"
    printf '\n'
}

record_step() {
    printf '%s\n' "$1" >> "$state_dir/steps.log"
}

show_progress() {
    printf 'Completed bootstrap steps:\n'
    if [[ -s $state_dir/steps.log ]]; then
        sed 's/^/  - /' "$state_dir/steps.log"
    else
        printf '  (none recorded)\n'
    fi
}

setup_hostname() {
    local current requested

    current=$(hostnamectl --static)
    header '[1/5] Hostname' >&3
    printf 'Hostname [%s]: ' "$current" >&3
    IFS= read -r requested <&3 || fail 'Could not read hostname.'
    requested=${requested:-$current}

    if [[ $requested == "$current" ]]; then
        printf 'Hostname is already %s. Skipping.\n' "$current"
        return
    fi

    if [[ ! $requested =~ ^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$ ]]; then
        fail 'Use a hostname of 1–63 lowercase letters, digits, or hyphens, starting and ending with a letter or digit.'
    fi

    hostnamectl set-hostname "$requested"
    success "Hostname set to $requested."
}

setup_ubuntu_user() {
    local password confirmation

    header '[2/5] Ubuntu account' >&3
    printf '%s\n' \
        'Testpress Vault: https://vault.testpress.in' \
        '  Existing project: Copy the saved project password.' \
        '  New project: Create an entry and generate a 16-character password here:' \
        '               https://vault.testpress.in/#/tools/generator' \
        '               Save the entry, then paste the password below.' >&3
    if getent passwd ubuntu >/dev/null; then
        printf 'The ubuntu account already exists. This will set its password and ensure sudo access.\n' >&3
    fi

    printf '\nPassword for ubuntu (hidden): ' >&3
    IFS= read -rs password <&3 || fail 'Could not read password.'
    printf '\nConfirm password (hidden): ' >&3
    IFS= read -rs confirmation <&3 || fail 'Could not read password confirmation.'
    printf '\n' >&3

    [[ -n $password ]] || fail 'Password cannot be empty.'
    [[ $password == "$confirmation" ]] || fail 'Passwords do not match.'

    if ! getent passwd ubuntu >/dev/null; then
        useradd --create-home --shell /bin/bash ubuntu
    fi
    printf 'ubuntu:%s\n' "$password" | chpasswd
    unset password confirmation
    usermod --append --groups sudo ubuntu
    success 'The ubuntu account is configured with sudo access.'
}

setup_open_file_limit() {
    local drop_in_dir=/etc/systemd/system.conf.d

    install -d -m 0755 "$drop_in_dir"
    install -m 0644 /dev/stdin "$drop_in_dir/60-server-bootstrap-nofile.conf" <<'EOF'
[Manager]
DefaultLimitNOFILE=65536:524288
EOF
    systemctl daemon-reload
}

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
    header '[3/5] Warpgate and firewall' >&3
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
    record_step "${setup_steps[2]}"
    backup_ufw before-setup
    apply_ufw default deny incoming
    apply_ufw default allow outgoing
    apply_ufw allow from "$bastion" to any port "$port" proto tcp comment server-bootstrap-warpgate
    if [[ -n $setup_source ]]; then
        apply_ufw allow from "$setup_source" to any port "$port" proto tcp comment server-bootstrap-temporary
    fi
    apply_ufw --force enable
    printf '%s\n' "$bastion" "$setup_source" "$port" "$target" > "$state_dir/pending"
    record_step "${setup_steps[3]}"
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
    header '[4/5] Create the Warpgate SSH target'
    bold '1. Open Warpgate Admin'
    printf '\n   '
    paint 36 'https://access.testpress.in/@warpgate/admin#/config/targets/create/Ssh'
    printf '\n\n'

    bold '2. Enter the target details'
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
    bold '3. Check host key'
    printf '\n   Click Trust only if this Ed25519 fingerprint matches:\n   '
    paint '1;33' "$fingerprint"
    printf '\n\n'

    bold '4. Save and grant access'
    printf '\n   Click Update configuration. Have an admin grant the appropriate access role.\n\n'
    info 'If Check host key is unavailable, save with roles unset, then reopen the target.'
    info 'If you lack access, share these details with an admin or target-adder.'
    header 'NEXT: Run finalization from Warpgate'
    printf '%s\n' \
        'Keep this admin session open. Once the target is trusted and access is granted,' \
        'log in from your workstation (replace <your-email> and adjust the target name if needed):' ''
    paint '1;32' "  ssh -p 2222 \"<your-email>:$(hostnamectl --static)@access.testpress.in\""
    printf '\n\nThen run this on the target:\n\n'
    paint '1;32' '  curl -fsSL https://raw.githubusercontent.com/testpress/server-bootstrap/main/bootstrap.sh | bash -s -- --finalize-ssh'
    printf '\n\nSetup is saved. The temporary SSH rule remains in place until you approve removal.\n'
}

finalize_ssh() {
    local connection=$1 client client_port target target_port
    local setup_source port answer step
    local -a pending
    for step in "${setup_steps[@]}"; do
        if [[ ! -f $state_dir/steps.log ]] || ! grep -Fxq -- "$step" "$state_dir/steps.log"; then
            fail "Setup is incomplete (missing $step). Complete --setup on this server before finalizing."
        fi
    done
    [[ -f $state_dir/pending ]] || fail 'No pending SSH setup. Run --setup on this server first.'
    mapfile -t pending < "$state_dir/pending"
    setup_source=${pending[1]}
    port=${pending[2]}
    read -r client client_port target target_port <<< "$connection"
    [[ $client == "${pending[0]}" && $target_port == "$port" && ${SUDO_USER:-} == ubuntu ]] ||
        fail 'Run --finalize-ssh as ubuntu from the configured Warpgate source and SSH port.'

    header '[5/5] Finalize SSH access'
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

run_with_sudo() {
    # Send the loaded script to the privileged Bash process, with prompts on /dev/tty.
    {
        printf '%s\n' 'set +x' 'set -euo pipefail'
        printf 'TERM=%q\nNO_COLOR=%q\n' "${TERM:-}" "${NO_COLOR:-}"
        declare -p state_dir setup_steps
        declare -f fail open_terminal paint bold info success warn header kv_line record_step show_progress setup_hostname \
            setup_ubuntu_user setup_open_file_limit valid_ipv4 valid_port read_setup_connection enroll_warpgate_key apply_ufw backup_ufw stage_ssh print_warpgate_setup \
            finalize_ssh run_with_sudo main
        printf '%s\n' 'main "$@"'
    } | sudo "$@"
}

main() {
    local -a setup_connection
    if (( EUID != 0 )) && [[ ${1:---setup} == --setup ]]; then
        run_with_sudo bash -s -- --setup "${2-${SSH_CONNECTION:-}}"
        return
    fi
    if [[ ${1:-} == --finalize-ssh ]]; then
        if (( EUID != 0 )); then
            [[ -n ${SSH_CONNECTION:-} ]] || fail 'Run this from a fresh Warpgate SSH session.'
            open_terminal
            warn 'Sudo may prompt for the ubuntu password. Warpgate may record hidden input.' >&3
            run_with_sudo bash -s -- --finalize-ssh "$SSH_CONNECTION"
            return
        fi
    fi
    (( EUID == 0 )) || fail 'Run this script with sudo or as root.'
    # shellcheck source=/dev/null
    . /etc/os-release
    [[ ${ID:-} == ubuntu ]] || fail 'This script requires Ubuntu.'
    getent group sudo >/dev/null || fail 'The sudo group is missing.'

    umask 077
    install -d -m 0700 "$state_dir"
    exec 4>"$state_dir/lock"
    flock -n 4 || fail 'Another bootstrap is running.'

    case ${1:---setup} in
        --status) show_progress ;;
        --finalize-ssh)
            open_terminal
            finalize_ssh "${2-${SSH_CONNECTION:-}}"
            ;;
        --setup)
            [[ ! -f $state_dir/completed ]] || fail 'SSH setup has already been finalized.'
            open_terminal
            setup_open_file_limit
            if [[ ! -f $state_dir/pending ]]; then
                read_setup_connection "${2-${SSH_CONNECTION:-}}" setup_connection
                : > "$state_dir/steps.log"
                setup_hostname
                record_step "${setup_steps[0]}"
                setup_ubuntu_user
                record_step "${setup_steps[1]}"
                stage_ssh "${setup_connection[@]}"
            fi
            print_warpgate_setup
            ;;
        *) fail 'Run without arguments for setup, or use --status or --finalize-ssh.' ;;
    esac
}

main "$@"
