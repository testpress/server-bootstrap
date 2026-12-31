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

    success 'Warpgate key installed for ubuntu.'
    if [[ ${pending[4]:-} == cloud ]]; then
        info "Allow inbound TCP ${pending[2]} from ${pending[0]} in your cloud firewall before testing Warpgate."
    fi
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
    printf '\nPress Enter after the Warpgate target is added (Ctrl+C to finish later): ' >&3
    if ! IFS= read -r _ <&3; then
        printf '\nSetup is saved. Re-run this script later to see the finalization command.\n'
        return 0
    fi
    header 'NEXT: Run finalization from Warpgate'
    printf '%s\n' \
        'Keep this admin session open. Once the target is trusted and access is granted,' \
        'log in from your workstation (replace <your-email> and adjust the target name if needed):' ''
    paint '1;32' "  ssh -p 2222 \"<your-email>:$(hostnamectl --static)@access.testpress.in\""
    printf '\n\nThen run this on the target:\n\n'
    paint '1;32' "  curl -fsSL https://raw.githubusercontent.com/testpress/server-bootstrap/main/${2:-dist/warpgate.sh} | bash -s -- --finalize-ssh"
    if [[ ${pending[4]:-} == cloud ]]; then
        printf '\n\nAfter verifying Warpgate access, remove any temporary setup SSH rule in your cloud firewall.\n'
    elif [[ -n ${pending[1]:-} ]]; then
        printf '\n\nSetup is saved. The temporary SSH rule remains in place until you approve removal.\n'
    else
        printf '\n\nSetup is saved. Existing firewall rules were preserved.\n'
    fi
}

read_setup_connection() {
    local connection=$1 configure_ufw=${3:-1} client client_port target port extra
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
        if (( configure_ufw )); then
            printf 'Temporary setup IPv4 address (Enter for none): ' >&3
            IFS= read -r client <&3 || fail 'Could not read setup source.'
            [[ -z $client ]] || valid_ipv4 "$client" || fail 'Invalid setup IPv4 address.'
        fi
    fi
    settings=("$client" "$target" "$port")
}

ufw_is_pristine() {
    local status rules
    require_ufw_ownership
    if command -v ufw >/dev/null; then
        status=$(LC_ALL=C ufw status) || fail 'Could not read UFW status.'
        rules=$(LC_ALL=C ufw show added) || fail 'Could not read UFW rules.'
        grep -Fxq 'IPV6=yes' /etc/default/ufw || fail 'Enable IPv6 handling in UFW before bootstrapping.'
        [[ $status == 'Status: inactive' && ! $rules =~ (^|$'\n')ufw[[:blank:]] ]] || return 1
    fi
    return 0
}

require_pristine_ufw() {
    ufw_is_pristine ||
        fail 'UFW already has a policy. Use bootstrap.sh --harden to add SSH allows to active UFW.'
}

show_existing_ufw_summary() {
    local status
    status=$(LC_ALL=C ufw status) || fail 'Could not read UFW status.'
    if grep -Fxq 'Status: active' <<< "$status"; then
        LC_ALL=C ufw status verbose 2>/dev/null | awk '/^Default:/ { print; exit }' >&3 || true
        LC_ALL=C ufw status numbered >&3 || true
    else
        printf 'UFW is currently inactive, with saved rules:\n' >&3
        LC_ALL=C ufw show added >&3 || true
    fi
}

check_warpgate_keys() {
    printf '%s\n' "$warpgate_key" | ssh-keygen -lf /dev/stdin >/dev/null || fail 'Invalid Warpgate public key.'
    [[ -r /etc/ssh/ssh_host_ed25519_key.pub ]] || fail 'The target SSH host key is missing.'
}

stage_ssh_cloud_firewall() {
    local target=$1 port=$2
    header '[3/5] Warpgate and cloud firewall' >&3
    check_warpgate_keys
    enroll_warpgate_key "$warpgate_source" "$warpgate_key"
    record_step warpgate-key-enrolled
    record_step cloud-firewall-selected
    printf '%s\n' "$warpgate_source" "" "$port" "$target" cloud > "$state_dir/pending"
}

stage_ssh_existing_ufw() {
    local target=$1 port=$2
    local status rules answer need_rule=0 has_broad_ssh=0
    header "${3:-Warpgate and existing firewall}" >&3

    check_warpgate_keys
    require_ufw_ownership
    grep -Fxq 'IPV6=yes' /etc/default/ufw || fail 'Enable IPv6 handling in UFW before bootstrapping.'

    status=$(LC_ALL=C ufw status) || fail 'Could not read UFW status.'
    if grep -Fxq 'Status: active' <<< "$status"; then
        rules=$status
    else
        rules=$(LC_ALL=C ufw show added) || fail 'Could not read UFW rules.'
    fi

    if grep -Fxq 'Status: active' <<< "$status"; then
        if ! ufw_has_ssh_allow "$rules" "$warpgate_source" "$port"; then
            need_rule=1
        fi
        if awk -v port="$port" '
            { sub(/ #.*/, ""); $1 = $1 }
            $0 ~ ("^" port "/tcp ALLOW( IN)? (Anywhere|0\\.0\\.0\\.0/0|::/0)($| )") { found = 1 }
            END { exit !found }
        ' <<< "$rules"; then
            has_broad_ssh=1
        fi
    else
        if ! grep -Eq "^ufw allow from ${warpgate_source//./\\.} to any port ${port} proto tcp( |$)" <<< "$rules"; then
            need_rule=1
        fi
    fi

    printf 'Existing UFW rules and defaults will be preserved unchanged.\n' >&3
    show_existing_ufw_summary
    if (( has_broad_ssh )); then
        warn "A broad existing allow rule covers TCP/$port; it will remain in place and may allow SSH from any source." >&3
    fi

    printf '\nPlanned Warpgate changes:\n' >&3
    printf '  • Ensure Warpgate SSH key is enrolled for ubuntu (restricted to %s)\n' "$warpgate_source" >&3
    if (( need_rule )); then
        printf '  • Append UFW rule: allow TCP %s from %s (comment: server-bootstrap-warpgate)\n' "$port" "$warpgate_source" >&3
        if ! grep -Fxq 'Status: active' <<< "$status"; then
            printf '  • UFW will remain inactive until you enable it.\n' >&3
        fi
    else
        printf '  • UFW already allows TCP %s from %s (no firewall rule change needed)\n' "$port" "$warpgate_source" >&3
    fi
    printf '  • Node Exporter (optional) can be set up next; it only manages TCP 9100 rules.\n' >&3

    if (( need_rule )); then
        confirm_firewall_plan before-setup || fail 'Firewall changes declined.'
    else
        printf '\nApply Warpgate key setup? [y/N] ' >&3
        IFS= read -r answer <&3 && [[ ${answer,,} == y || ${answer,,} == yes ]] || fail 'Setup declined.'
    fi

    enroll_warpgate_key "$warpgate_source" "$warpgate_key"
    record_step warpgate-key-enrolled
    if (( need_rule )); then
        backup_ufw before-setup
        apply_ufw allow from "$warpgate_source" to any port "$port" proto tcp comment server-bootstrap-warpgate
    fi
    printf '%s\n' "$warpgate_source" "" "$port" "$target" > "$state_dir/pending"
    record_step ufw-staged
}

stage_ssh() {
    local setup_source=$1 target=$2 port=$3
    local source item proto svc_port comment kind label answer key temp_setup_source=
    local -a sources service_rules=() planned=() more_rules=()
    header "${4:-Warpgate and firewall}" >&3

    check_warpgate_keys
    require_pristine_ufw
    show_listener_inventory

    printf '\nFirewall setup will enable UFW (deny all other incoming traffic, allow outgoing).\n' >&3
    printf 'SSH access from Warpgate (%s) is always allowed' "$warpgate_source" >&3
    if [[ -n $setup_source && $setup_source != "$warpgate_source" ]]; then
        printf '; your current IP (%s) is allowed temporarily until --finalize-ssh.\n' "$setup_source" >&3
    else
        printf '.\n' >&3
    fi
    read_ssh_sources sources
    read_service_allow_rules service_rules

    while :; do
        planned=()
        temp_setup_source=
        planned+=("tcp|$port|$warpgate_source|server-bootstrap-warpgate|permanent|Warpgate SSH")
        for source in "${sources[@]}"; do
            [[ $source != "$warpgate_source" ]] || continue
            planned+=("tcp|$port|$source|server-bootstrap-ssh-allow|permanent|Additional SSH source")
        done
        if [[ -n $setup_source && $setup_source != "$warpgate_source" && " ${sources[*]} " != *" $setup_source "* ]]; then
            temp_setup_source=$setup_source
            planned+=("tcp|$port|$setup_source|server-bootstrap-temporary|temporary|Your current SSH IP, remove with --finalize-ssh")
        fi
        for item in "${service_rules[@]}"; do
            IFS='|' read -r proto svc_port source <<< "$item"
            planned+=("$proto|$svc_port|$source|server-bootstrap-service|permanent|Selected service")
        done

        # Keep the first rule when SSH and service selections overlap.
        local -a deduped=()
        local -A seen_rule=()
        for item in "${planned[@]}"; do
            IFS='|' read -r proto svc_port source comment kind label <<< "$item"
            key="$proto|$svc_port|$source"
            if [[ -n ${seen_rule[$key]:-} ]]; then
                continue
            fi
            seen_rule[$key]=1
            deduped+=("$item")
        done
        planned=("${deduped[@]}")

        local -A has_any=() has_specific=()
        for item in "${planned[@]}"; do
            IFS='|' read -r proto svc_port source comment kind label <<< "$item"
            if [[ $source == 0.0.0.0/0 || $source == ::/0 ]]; then
                has_any["$proto|$svc_port"]=1
            else
                has_specific["$proto|$svc_port"]=1
            fi
        done
        for item in "${!has_any[@]}"; do
            if [[ -n ${has_specific[$item]:-} ]]; then
                warn "Unrestricted and specific sources were both selected for ${item//|//}; UFW applies broader rules first."
            fi
        done

        header 'Planned firewall changes' >&3
        printf 'UFW will block all other incoming traffic. Only the rules below will be allowed (outgoing is allowed):\n' >&3
        printf '\nAllow rules:\n' >&3
        for item in "${planned[@]}"; do
            IFS='|' read -r proto svc_port source comment kind label <<< "$item"
            if [[ $source == 0.0.0.0/0 || $source == ::/0 ]]; then
                printf '  • %-4s %-5s from %-18s — %s (%s, unrestricted)\n' \
                    "${proto^^}" "$svc_port" "any [$source]" "$label" "$kind" >&3
            else
                printf '  • %-4s %-5s from %-18s — %s (%s)\n' \
                    "${proto^^}" "$svc_port" "$source" "$label" "$kind" >&3
            fi
        done
        printf '\nBefore you apply:\n' >&3
        printf '  • Nothing changes until you confirm below.\n' >&3
        printf '  • Keep this session open and verify a fresh Warpgate login before running --finalize-ssh.\n' >&3
        printf '  • Docker-published ports can bypass UFW — review them separately.\n' >&3
        printf '\nBackup location: %s/ufw-before-setup-*\n' "$state_dir" >&3
        printf 'Apply these rules, add more firewall rules, or cancel? [y=apply / a=add more / N=cancel]: ' >&3
        IFS= read -r answer <&3 || fail 'Firewall changes declined.'
        case ${answer,,} in
            y|yes) break ;;
            a|add)
                more_rules=()
                read_service_allow_rules more_rules
                service_rules+=("${more_rules[@]}")
                ;;
            *) fail 'Firewall changes declined.' ;;
        esac
    done

    command -v ufw >/dev/null || apt-get install -y ufw
    grep -Fxq 'IPV6=yes' /etc/default/ufw || fail 'Enable IPv6 handling in UFW before bootstrapping.'

    enroll_warpgate_key "$warpgate_source" "$warpgate_key"
    record_step warpgate-key-enrolled
    backup_ufw before-setup
    apply_ufw default deny incoming
    apply_ufw default allow outgoing
    for item in "${planned[@]}"; do
        IFS='|' read -r proto svc_port source comment kind label <<< "$item"
        apply_ufw allow from "$source" to any port "$svc_port" proto "$proto" comment "$comment"
    done
    apply_ufw --force enable
    printf '%s\n' "$warpgate_source" "$temp_setup_source" "$port" "$target" > "$state_dir/pending"
    record_step ufw-staged
}

finalize_ssh() {
    local connection=$1 client client_port target target_port
    local setup_source port answer step rules rule_number firewall_step=ufw-staged
    local -a pending
    [[ -f $state_dir/pending ]] || fail 'No pending SSH setup. Run Warpgate setup on this server first.'
    mapfile -t pending < "$state_dir/pending"
    if [[ ${pending[4]:-} == cloud ]]; then
        firewall_step=cloud-firewall-selected
    fi
    for step in warpgate-key-enrolled "$firewall_step"; do
        if [[ ! -f $state_dir/steps.log ]] || ! grep -Fxq -- "$step" "$state_dir/steps.log"; then
            fail "Setup is incomplete (missing $step). Complete Warpgate setup on this server before finalizing."
        fi
    done
    setup_source=${pending[1]}
    port=${pending[2]}
    read -r client client_port target target_port <<< "$connection"
    [[ $client == "${pending[0]}" && $target_port == "$port" && ${SUDO_USER:-} == ubuntu ]] ||
        fail 'Run --finalize-ssh as ubuntu from the configured Warpgate source and SSH port.'

    header "${2:-Finalize SSH access}"
    printf 'Verified SSH source: %s (target port %s).\n' "$client" "$port"
    printf 'Keep your original admin session open.\n\n'
    if [[ ${pending[4]:-} == cloud ]]; then
        info 'Remove any temporary setup SSH rule in your cloud firewall.'
    elif [[ -n $setup_source ]]; then
        # Older releases scheduled this rollback. Do not race a pending rule restore.
        if systemctl is-active --quiet server-bootstrap-ssh-rollback.timer server-bootstrap-ssh-rollback.service; then
            fail 'Wait for the SSH rollback from the older bootstrap run to finish before retrying.'
        fi
        printf 'Setup temporarily allowed direct SSH from your setup IP %s (TCP port %s).\n' "$setup_source" "$port" >&3
        warn 'Remove the temporary SSH rule? [y/N]' >&3
        printf '> ' >&3
        if ! IFS= read -r answer <&3 || [[ ${answer,,} != y && ${answer,,} != yes ]]; then
            fail 'Temporary SSH rule was not removed.'
        fi
        rules=$(LC_ALL=C ufw status numbered) || fail 'Could not read numbered UFW rules.'
        rule_number=$(awk -v rule="$port/tcp ALLOW IN $setup_source # server-bootstrap-temporary" '
            /^[[:space:]]*\[[[:space:]]*[0-9]+\]/ {
                number = $0
                sub(/\].*/, "", number)
                gsub(/[^0-9]/, "", number)
                sub(/^[^]]*\][[:space:]]*/, "")
                $1 = $1
                if ($0 == rule) { print number; count++ }
            }
            END { if (count > 1) exit 1 }
        ' <<< "$rules") || fail 'Multiple matching temporary rules. Review numbered UFW rules.'
        if [[ -n $rule_number ]]; then
            backup_ufw before-finalize
            apply_ufw --force delete allow from "$setup_source" to any port "$port" proto tcp
        else
            warn 'The bootstrap-owned temporary rule is absent. Existing rules were preserved.'
        fi
    else
        printf 'No temporary SSH rule to remove.\n' >&3
    fi
    mv -- "$state_dir/pending" "$state_dir/completed"
    record_step ssh-finalized
    if [[ ${pending[4]:-} == cloud ]]; then
        success 'Warpgate SSH verification complete.'
        return
    fi
    success 'SSH firewall finalization complete.'
    header 'Final firewall rules'
    LC_ALL=C ufw status verbose 2>/dev/null | awk '/^Default:/ { print; print ""; exit }' || true
    LC_ALL=C ufw status numbered
    printf '\nAll other incoming traffic is denied by the default incoming policy.\n'
}
