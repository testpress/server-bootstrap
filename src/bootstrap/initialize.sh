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
    local password confirmation groups

    header '[2/5] Ubuntu account' >&3
    if getent passwd ubuntu >/dev/null; then
        groups=$(id -nG ubuntu) && [[ " $groups " == *' sudo '* ]] ||
            fail 'The existing ubuntu account needs sudo access. Review its permissions before running setup.'
        info 'Keeping the existing ubuntu account and password.'
        return
    fi
    printf '%s\n' \
        'Testpress Vault: https://vault.testpress.in' \
        '  Existing project: Copy the saved project password.' \
        '  New project: Create an entry and generate a 16-character password here:' \
        '               https://vault.testpress.in/#/tools/generator' \
        '               Save the entry, then paste the password below.' >&3
    printf '\nPassword for ubuntu (hidden): ' >&3
    IFS= read -rs password <&3 || fail 'Could not read password.'
    printf '\nConfirm password (hidden): ' >&3
    IFS= read -rs confirmation <&3 || fail 'Could not read password confirmation.'
    printf '\n' >&3

    [[ -n $password ]] || fail 'Password cannot be empty.'
    [[ $password == "$confirmation" ]] || fail 'Passwords do not match.'

    useradd --create-home --shell /bin/bash ubuntu
    printf 'ubuntu:%s\n' "$password" | chpasswd
    unset password confirmation
    usermod --append --groups sudo ubuntu
    success 'The ubuntu account is configured with sudo access.'
}

offer_setup() {
    local prompt=$1 answer
    shift
    printf '\n%s [y/N] ' "$prompt" >&3
    if IFS= read -r answer <&3; then
        case ${answer,,} in
            y|yes) "$@" || return "$?" ;;
        esac
    fi
    return 0
}

bootstrap() {
    local mode=$1 connection=$2 optional_result=0
    local -a setup_connection
    if (( EUID != 0 )); then
        case $mode in
            --setup)
                run_with_sudo bootstrap "$mode" "$connection" setup_hostname setup_ubuntu_user offer_setup
                return
                ;;
            --finalize-ssh)
                warn_finalize
                run_with_sudo bootstrap "$mode" "$SSH_CONNECTION" setup_hostname setup_ubuntu_user
                return
                ;;
        esac
    fi
    require_root
    lock_bootstrap

    case $mode in
        --status) show_progress ;;
        --finalize-ssh)
            open_terminal
            finalize_ssh "$connection" '[5/5] Finalize SSH access'
            ;;
        --setup)
            [[ ! -f $state_dir/completed ]] || fail 'SSH setup has already been finalized.'
            open_terminal
            if [[ ! -f $state_dir/pending ]]; then
                read_setup_connection "$connection" setup_connection
                require_pristine_ufw
                : > "$state_dir/steps.log"
                setup_hostname
                record_step hostname-configured
                setup_ubuntu_user
                record_step ubuntu-sudo-ready
                stage_ssh "${setup_connection[@]}" '[3/5] Warpgate and firewall'
            fi
            if ! offer_setup 'Set up Testpress NetBird on this server?' netbird_setup; then
                optional_result=1
                warn 'NetBird setup did not complete. Resume later with dist/netbird.sh.'
            fi
            if ! offer_setup 'Set up Node Exporter for Testpress monitoring?' node_exporter_setup; then
                optional_result=1
                warn 'Node Exporter setup did not complete. Resume later with dist/node-exporter.sh.'
            fi
            print_warpgate_setup '[4/5] Create the Warpgate SSH target' dist/bootstrap.sh
            return "$optional_result"
            ;;
        *) fail 'Run without arguments for setup, or use --status or --finalize-ssh.' ;;
    esac
}
