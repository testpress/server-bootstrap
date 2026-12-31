setup_hostname() {
    local current requested

    current=$(hostnamectl --static)
    header '[1/5] Hostname' >&3
    printf 'Hostname (Enter to keep %s): ' "$current" >&3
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
    local password confirmation groups answer exists=0

    header '[2/5] Ubuntu account' >&3
    if getent passwd ubuntu >/dev/null; then
        groups=$(id -nG ubuntu 2>/dev/null) || fail 'Could not read ubuntu group memberships.'
        [[ " $groups " == *' sudo '* ]] ||
            fail 'The ubuntu account exists but does not have sudo access. Grant sudo access required by Warpgate before running setup.'
        exists=1
        info 'Found existing ubuntu sudo account. Existing users, sudo memberships, and SSH keys will be preserved.'
        printf 'Change the ubuntu password? [y/N] ' >&3
        if ! IFS= read -r answer <&3; then
            fail 'Could not read password change confirmation.'
        fi
        case ${answer,,} in
            y|yes) ;;
            *)
                success 'Keeping the existing ubuntu account and password.'
                return
                ;;
        esac
    else
        printf '%s\n' \
            'No ubuntu account was found.' \
            'The current Warpgate setup expects an ubuntu sudo account for target access.' \
            'Existing users, passwords, sudo memberships, and SSH keys will not be changed.' >&3
        printf 'Create the ubuntu sudo account now? [y/N] ' >&3
        if ! IFS= read -r answer <&3; then
            fail 'Could not read account creation confirmation.'
        fi
        case ${answer,,} in
            y|yes) ;;
            *)
                info 'Ubuntu account was not created. Exiting before making setup changes.'
                exit 0
                ;;
        esac
    fi

    printf '%s\n' \
        'Testpress Vault: https://vault.testpress.in' \
        '  Existing project: Copy the saved project password.' \
        '  New project: Create an entry and generate a 16-character password here:' \
        '               https://vault.testpress.in/#/tools/generator' \
        '               Save the entry, then paste the password below.' >&3
    printf 'Set a password for the ubuntu account. Input is hidden.\n' >&3
    printf 'Ubuntu password (hidden): ' >&3
    IFS= read -rs password <&3 || fail 'Could not read password.'
    printf '\nConfirm password (hidden): ' >&3
    IFS= read -rs confirmation <&3 || fail 'Could not read password confirmation.'
    printf '\n' >&3

    [[ -n $password ]] || fail 'Password cannot be empty.'
    [[ $password == "$confirmation" ]] || fail 'Passwords do not match.'

    if (( ! exists )); then
        useradd --create-home --shell /bin/bash ubuntu
    fi
    printf 'ubuntu:%s\n' "$password" | chpasswd
    unset password confirmation
    if (( exists )); then
        success 'The ubuntu password was updated.'
    else
        usermod --append --groups sudo ubuntu
        success 'The ubuntu account was created with sudo access.'
    fi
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

offer_hardening() {
    header 'Optional hardening' >&3
    printf 'Hardening would run these checks and changes (you confirm before anything is modified):\n' >&3
    printf '  • Run a fresh Lynis audit and check permissions/ownership on server-bootstrap-managed files (FILE-7524):\n' >&3
    printf '    - %s (root:root 700)\n' "$state_dir" >&3
    printf '    - %s (root:root 644, if present)\n' "$(netbird_resolved_dropin)" >&3
    printf '  • Show current vs proposed values and impact before applying any fix.\n' >&3
    printf '  • Re-run Lynis to confirm cleared findings. Unmapped findings remain advisory.\n' >&3
    printf '  • Extra SSH allow rules can be added after --finalize-ssh via dist/bootstrap.sh --harden.\n' >&3
    local answer
    printf '\nRun hardening now? [y/N] ' >&3
    if IFS= read -r answer <&3; then
        case ${answer,,} in
            y|yes)
                lynis_remediation || return "$?"
                hardening_ran=1
                ;;
        esac
    fi
    return 0
}

show_completed_summary() {
    local ssh_port=22 host format=text
    local pass_count=0 warn_count=0 missing_count=0 error_count=0
    local -a completed=()

    if [[ -f $state_dir/completed ]]; then
        mapfile -t completed < "$state_dir/completed"
        ssh_port=${completed[2]:-22}
    fi
    host=$(hostnamectl --static 2>/dev/null || hostname 2>/dev/null || printf 'unknown')

    header 'Server setup is already complete'
    printf 'Verified status:\n'
    audit_testpress_firewall "$ssh_port" || true
    audit_netbird || true
    printf '\nSummary:\n'
    printf '  • Hostname: %s\n' "$host"
    printf '  • Checks: %d passed | %d warnings | %d missing | %d errors\n' \
        "$pass_count" "$warn_count" "$missing_count" "$error_count"
    printf '\n'
    show_progress
    printf '\nNext steps:\n'
    printf '  • Full security audit (Lynis, Docker Bench, policies): sudo dist/bootstrap.sh --audit\n'
    printf '  • Add SSH allow rules or run Lynis remediations:       sudo dist/bootstrap.sh --harden\n'
    printf '  • Show recorded steps only:                            sudo dist/bootstrap.sh --status\n'
}

bootstrap() {
    local mode=$1 connection=$2 optional_result=0 ssh_port=22
    local -a setup_connection pending
    if (( EUID != 0 )); then
        case $mode in
            --setup)
                run_with_sudo bootstrap "$mode" "$connection" setup_hostname setup_ubuntu_user offer_setup offer_hardening show_completed_summary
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
            if [[ -f $state_dir/completed ]]; then
                show_completed_summary
                return 0
            fi
            open_terminal
            if [[ ! -f $state_dir/pending ]]; then
                local configure_ufw=1 keep_existing_ufw=0 answer
                while :; do
                    printf '\nConfigure UFW on this server? Choose no to manage access in your cloud firewall. [Y/n] ' >&3
                    IFS= read -r answer <&3 || fail 'Could not read firewall choice.'
                    case ${answer,,} in
                        ''|y|yes) break ;;
                        n|no) configure_ufw=0; break ;;
                        *) printf 'Enter yes or no.\n' >&3 ;;
                    esac
                done
                read_setup_connection "$connection" setup_connection "$configure_ufw"
                if (( configure_ufw )) && ! ufw_is_pristine; then
                    header 'Existing UFW policy detected' >&3
                    show_existing_ufw_summary
                    printf '\nKeep existing UFW rules and only add Warpgate SSH (and optional Node Exporter)? [y/N] ' >&3
                    if ! IFS= read -r answer <&3 || [[ ${answer,,} != y && ${answer,,} != yes ]]; then
                        fail 'UFW already has a policy. Use bootstrap.sh --harden to add SSH allows to active UFW.'
                    fi
                    keep_existing_ufw=1
                fi
                setup_ubuntu_user
                : > "$state_dir/steps.log"
                setup_hostname
                record_step hostname-configured
                record_step ubuntu-sudo-ready
                if (( ! configure_ufw )); then
                    stage_ssh_cloud_firewall "${setup_connection[1]}" "${setup_connection[2]}"
                elif (( keep_existing_ufw )); then
                    stage_ssh_existing_ufw "${setup_connection[1]}" "${setup_connection[2]}" '[3/5] Warpgate and existing firewall'
                else
                    stage_ssh "${setup_connection[@]}" '[3/5] Warpgate and firewall'
                fi
            fi
            if ! offer_setup 'Set up Testpress NetBird on this server?' netbird_setup; then
                optional_result=1
                warn 'NetBird setup did not complete. Resume later with dist/netbird.sh.'
            fi
            mapfile -t pending < "$state_dir/pending"
            ssh_port=${pending[2]:-22}
            if [[ ${pending[4]:-} == cloud ]]; then
                info 'Skipping Node Exporter setup, which requires UFW to restrict TCP 9100 to 65.21.236.56.'
            elif ! offer_setup 'Set up Node Exporter for Testpress monitoring?' node_exporter_setup; then
                optional_result=1
                warn 'Node Exporter setup did not complete. Resume later with dist/node-exporter.sh.'
            fi
            if ! security_audit text "$ssh_port" 0; then
                warn 'One or more security audit checks reported an error. Review the output above.'
            fi
            local hardening_ran=0
            if ! offer_hardening; then
                warn 'Hardening did not complete. Run dist/bootstrap.sh --harden later to retry.'
            elif (( hardening_ran )); then
                info 'Re-running security audit after hardening…'
                if ! security_audit text "$ssh_port" 0; then
                    warn 'One or more security audit checks reported an error. Review the output above.'
                fi
            fi
            print_warpgate_setup '[4/5] Create the Warpgate SSH target' dist/bootstrap.sh
            return "$optional_result"
            ;;
        *) fail 'Run without arguments for setup, or use --status or --finalize-ssh.' ;;
    esac
}
