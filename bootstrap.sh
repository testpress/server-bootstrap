#!/usr/bin/env bash
set +x
set -euo pipefail

state_dir=/var/lib/server-bootstrap
installer=https://raw.githubusercontent.com/testpress/server-bootstrap/main/bootstrap.sh
setup_steps=(hostname-configured ubuntu-sudo-and-password-configured warpgate-key-enrolled ufw-staged)

fail() {
    printf 'Error: %s\n' "$*" >&2
    exit 1
}

open_terminal() {
    { exec 3<>/dev/tty; } 2>/dev/null || fail 'Run this script from an interactive terminal.'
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
    printf '\n=== 1. Hostname ===\n\n' >&3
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
    printf 'Hostname set to %s.\n' "$requested"
}

setup_ubuntu_user() {
    local password confirmation

    printf '\n=== 2. Ubuntu account ===\n\n' >&3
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
    printf 'The ubuntu account is configured with sudo access.\n'
}

valid_ipv4() {
    local octet
    [[ $1 =~ ^(0|[1-9][0-9]{0,2})\.(0|[1-9][0-9]{0,2})\.(0|[1-9][0-9]{0,2})\.(0|[1-9][0-9]{0,2})$ ]] || return 1
    for octet in ${1//./ }; do
        (( octet <= 255 )) || return 1
    done
}

enroll_warpgate_key() {
    local source=$1 key=$2

    runuser -u ubuntu -- bash -eu -c '
        umask 077
        mkdir -p "$HOME/.ssh"
        chmod 700 "$HOME/.ssh"
        keys="$HOME/.ssh/authorized_keys"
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
    ' bash "$source" "$key"
}

stage_ssh() {
    local connection=$1 client client_port target port extra setup_source
    local bastion=46.62.209.94
    local key='ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOxlcrk0KFA5BRfjzspFZ4dq8fJ7eB/LUUZu2n/qEJiM'
    printf '\n=== 3. Warpgate and firewall ===\n\n' >&3
    read -r client client_port target port extra <<< "$connection"
    if [[ -n $connection ]]; then
        valid_ipv4 "$client" && [[ $port =~ ^[1-9][0-9]{0,4}$ ]] &&
            (( port <= 65535 )) && [[ -z $extra ]] ||
            fail 'Expected an IPv4 SSH session. Use the provisioning console otherwise.'
    else
        printf 'Target SSH port [22]: ' >&3
        IFS= read -r port <&3 || fail 'Could not read SSH port.'
        port=${port:-22}
        [[ $port =~ ^[1-9][0-9]{0,4}$ ]] && (( port <= 65535 )) || fail 'Invalid SSH port.'
    fi

    printf 'Using Warpgate source IPv4 address %s.\n' "$bastion"
    setup_source=$client
    if [[ -z $connection ]]; then
        printf 'Temporary setup IPv4 address (Enter for none): ' >&3
        IFS= read -r setup_source <&3 || fail 'Could not read setup source.'
    fi
    [[ -z $setup_source ]] || valid_ipv4 "$setup_source" || fail 'Invalid setup IPv4 address.'
    [[ $setup_source != "$bastion" ]] || setup_source=

    printf '%s\n' "$key" | ssh-keygen -lf /dev/stdin || fail 'Invalid Warpgate public key.'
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
    ufw default deny incoming
    ufw default allow outgoing
    ufw allow from "$bastion" to any port "$port" proto tcp comment server-bootstrap-warpgate
    if [[ -n $setup_source ]]; then
        ufw allow from "$setup_source" to any port "$port" proto tcp comment server-bootstrap-temporary
    fi
    ufw --force enable
    printf '%s\n' "$bastion" "$setup_source" "$port" > "$state_dir/pending"
    record_step "${setup_steps[3]}"
}

print_resume() {
    local -a pending
    mapfile -t pending < "$state_dir/pending"

    printf '\nWarpgate target details\n'
    printf '  Target name: %s (or the name from your rollout checklist)\n' "$(hostnamectl --static)"
    printf '  Target host: this server’s IPv4 address as reached from the bastion\n'
    printf '  Target port: %s\n  Username: ubuntu\n' "${pending[2]}"
    printf '  Target public host key:\n'
    cut -d ' ' -f 1,2 /etc/ssh/ssh_host_ed25519_key.pub
    printf '  Target host key fingerprint:\n'
    ssh-keygen -E sha256 -lf /etc/ssh/ssh_host_ed25519_key.pub

    printf '\n%s\n' \
        '1. If you have the target-adder role, open https://access.testpress.in/@warpgate/admin.' \
        '   Go to Config > Targets > Add target > SSH and enter the target details above.' \
        '   Choose Direct connection, Warpgate’s own private keys, and client-ed25519.' \
        '   Select Update configuration and leave roles unset.' \
        '   Without target-creation access, send the target name, reachable IPv4 address,' \
        '   SSH port, username, and public host key to your Warpgate admin or target-adder.' \
        '   Ask them to create the target. Share only the target details, never passwords or private keys.' \
        '2. Share the public host key or fingerprint above with a Warpgate admin.' \
        '   In the target configuration, click Check host key and compare the displayed' \
        '   key or fingerprint with the verified target value. Click Trust only if it' \
        '   matches, then grant the appropriate role. No key needs to be pasted into the portal.' \
        '3. Keep your setup session open. Open a fresh Warpgate SSH session as ubuntu,' \
        '   then run this command on the target:'
    printf '\n'
    printf 'curl -fsSL %s | bash -s -- --finalize-ssh\n' "$installer"
    printf '\nIf noninteractive sudo is unavailable, stop and arrange an approved admin path.\n'
    printf 'Do not enter the vault password in a recorded session.\n'
}

finalize_ssh() {
    local connection=$1 client client_port target target_port bastion setup_source port answer ufw_bin timer step
    local -a pending
    show_progress
    [[ ! -f $state_dir/completed ]] || fail 'SSH setup has already been finalized.'
    for step in "${setup_steps[@]}"; do
        if [[ ! -f $state_dir/steps.log ]] || ! grep -Fxq -- "$step" "$state_dir/steps.log"; then
            fail "Setup is incomplete (missing $step). Complete --setup on this server before finalizing."
        fi
    done
    [[ -f $state_dir/pending ]] || fail 'No pending SSH setup. Run --setup on this server first.'
    mapfile -t pending < "$state_dir/pending"
    bastion=${pending[0]}
    setup_source=${pending[1]}
    port=${pending[2]}
    read -r client client_port target target_port <<< "$connection"
    [[ $client == "$bastion" && $target_port == "$port" && ${SUDO_USER:-} == ubuntu ]] ||
        fail 'Resume as ubuntu in a fresh Warpgate session from the configured source and port.'
    open_terminal
    printf 'Confirm you authenticated through Warpgate (type yes): ' >&3
    IFS= read -r answer <&3 || fail 'Could not read confirmation.'
    [[ $answer == yes ]] || fail 'Warpgate login was not confirmed.'

    if [[ -n $setup_source ]]; then
        ufw_bin=$(command -v ufw)
        timer=server-bootstrap-ssh-rollback
        if systemctl is-active --quiet "$timer.timer" "$timer.service"; then
            fail 'Wait for the previous SSH rollback to finish before retrying.'
        fi
        systemd-run --quiet --unit="$timer" --on-active=120s -- "$ufw_bin" \
            allow from "$setup_source" to any port "$port" proto tcp comment server-bootstrap-temporary
        ufw --force delete allow from "$setup_source" to any port "$port" proto tcp
        printf 'Open another Warpgate session now. If it works, type yes here within 90 seconds: ' >&3
        if ! IFS= read -r -t 90 answer <&3 || [[ $answer != yes ]]; then
            fail 'Change not confirmed. The scheduled rollback will restore temporary SSH access.'
        fi
        systemctl stop "$timer.timer"
    fi
    mv -- "$state_dir/pending" "$state_dir/completed"
    record_step ssh-finalized
    printf 'SSH firewall finalization complete.\n'
}

run_with_sudo() {
    # Send the loaded script to the privileged Bash process, with prompts on /dev/tty.
    {
        printf '%s\n' 'set +x' 'set -euo pipefail'
        declare -p state_dir installer setup_steps
        declare -f fail open_terminal record_step show_progress setup_hostname \
            setup_ubuntu_user valid_ipv4 enroll_warpgate_key stage_ssh print_resume \
            finalize_ssh run_with_sudo main
        printf '%s\n' 'main "$@"'
    } | sudo "$@"
}

main() {
    if (( EUID != 0 )) && [[ ${1:---setup} == --setup ]]; then
        run_with_sudo bash -s -- --setup "${2-${SSH_CONNECTION:-}}"
        return
    fi
    if (( EUID != 0 )) && [[ ${1:-} == --finalize-ssh ]]; then
        [[ -n ${SSH_CONNECTION:-} ]] || fail 'Run this from a fresh Warpgate SSH session.'
        run_with_sudo -n bash -s -- --finalize-ssh "$SSH_CONNECTION"
        return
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
        --finalize-ssh) finalize_ssh "${2-${SSH_CONNECTION:-}}" ;;
        --setup)
            [[ ! -f $state_dir/completed ]] || fail 'SSH setup has already been finalized.'
            if [[ ! -f $state_dir/pending ]]; then
                open_terminal
                : > "$state_dir/steps.log"
                setup_hostname
                record_step "${setup_steps[0]}"
                setup_ubuntu_user
                record_step "${setup_steps[1]}"
                stage_ssh "${2-${SSH_CONNECTION:-}}"
            fi
            show_progress
            print_resume
            ;;
        *) fail 'Run without arguments for setup, or use --status or --finalize-ssh.' ;;
    esac
}

main "$@"
