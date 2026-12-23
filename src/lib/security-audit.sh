audit_result() {
    local check=$1 status=$2
    if [[ $format == prometheus ]]; then
        printf 'server_bootstrap_security_audit{check="%s",status="%s"} 1\n' "$check" "$status"
    else
        printf '%-28s %s\n' "$check" "$status"
    fi
}

audit_lynis() {
    local status=0 report=/var/log/lynis-report.dat
    if ! command -v lynis >/dev/null; then
        audit_result lynis missing
        return
    fi
    lynis audit system --quick --report-file "$report" >&2 || status=$?
    case $status in
        0|78)
            if (( status == 78 )) || grep -Fq 'warning[]=' "$report"; then
                audit_result lynis warning
            else
                audit_result lynis completed
            fi
            ;;
        *)
            audit_result lynis error
            return 1
            ;;
    esac
}

audit_docker_bench() {
    local bench
    if ! command -v docker >/dev/null; then
        audit_result docker_bench not_applicable
    elif ! bench=$(command -v docker-bench-security.sh); then
        audit_result docker_bench missing
    elif env -u DOCKER_CONTEXT -u DOCKER_HOST -u DOCKER_TLS_VERIFY -u DOCKER_CERT_PATH \
        "$bench" -l "$report_dir/docker-bench" >&2; then
        audit_result docker_bench completed
    else
        audit_result docker_bench error
        return 1
    fi
}

audit_netbird() {
    local profile status
    local -a config connection
    if ! command -v netbird >/dev/null; then
        audit_result netbird missing
        return
    fi
    if ! profile=$(netbird_profile_settings) || ! status=$(netbird_status); then
        audit_result netbird error
        return 1
    fi
    mapfile -t config <<< "$profile"
    mapfile -t connection <<< "$status"
    if is_testpress_netbird_management "${config[0]:-}" &&
        is_testpress_netbird_management "${connection[1]:-}" &&
        [[ ${config[3]:-} == ready && ${connection[0]:-} == Connected &&
        -n ${connection[2]:-} && ${connection[3]:-} == ssh-disabled ]] &&
        [[ $(netbird_resolver_target) == /run/systemd/resolve/stub-resolv.conf ]] &&
        netbird_dns_is_scoped "${config[1]}" >/dev/null 2>&1; then
        audit_result netbird pass
    else
        audit_result netbird warning
    fi
}

audit_testpress_firewall() {
    local port=$1 rules groups home
    if ! command -v ufw >/dev/null; then
        audit_result ufw missing
    elif ! rules=$(LC_ALL=C ufw status); then
        audit_result ufw error
        return 1
    elif grep -Fxq 'Status: active' <<< "$rules" && grep -Fxq 'IPV6=yes' /etc/default/ufw &&
        systemctl is-enabled --quiet ufw.service && (require_ufw_ownership) 2>/dev/null; then
        audit_result ufw pass
    else
        audit_result ufw warning
    fi

    if grep -Fxq 'Status: active' <<< "${rules:-}" && ufw_has_ssh_allow "$rules" "$warpgate_source" "$port"; then
        audit_result warpgate_ssh_allow pass
    else
        audit_result warpgate_ssh_allow warning
    fi
    if groups=$(id -nG ubuntu 2>/dev/null) && [[ " $groups " == *' sudo '* ]] &&
        home=$(getent passwd ubuntu | cut -d: -f6) && [[ $home == /* && $home != / ]] &&
        runuser -u ubuntu -- grep -Fxq -- "from=\"$warpgate_source\" $warpgate_key warpgate" \
            "$home/.ssh/authorized_keys" 2>/dev/null; then
        audit_result warpgate_account_key pass
    else
        audit_result warpgate_account_key warning
    fi
    if command -v ufw >/dev/null && node_exporter_firewall_ready 65.21.236.56; then
        audit_result monitoring_firewall pass
    else
        audit_result monitoring_firewall warning
    fi
}

security_audit() (
    local format=$1 port=$2 report_dir=/var/log/server-bootstrap-audit failed=0
    require_root
    valid_port "$port" || fail 'Invalid SSH port.'
    umask 077
    install -d -m 0700 "$report_dir" || fail 'Could not prepare the audit report directory.'
    exec 4>"$report_dir/lock"
    flock -n 4 || fail 'Another security audit is running.'

    if [[ $format == prometheus ]]; then
        printf '# HELP server_bootstrap_security_audit Latest result of a server security check.\n'
        printf '# TYPE server_bootstrap_security_audit gauge\n'
    fi
    audit_lynis || failed=1
    audit_docker_bench || failed=1
    audit_testpress_firewall "$port" || failed=1
    audit_netbird || failed=1
    return "$failed"
)
