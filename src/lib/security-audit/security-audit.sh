audit_result() {
    local check=$1 status=$2 detail=${3:-}
    if [[ $format == prometheus ]]; then
        printf 'server_bootstrap_security_audit{check="%s",status="%s"} 1\n' "$check" "$status"
    else
        case $status in
            pass|completed) pass_count=$((pass_count + 1)) ;;
            warning) warn_count=$((warn_count + 1)) ;;
            missing) missing_count=$((missing_count + 1)) ;;
            error) error_count=$((error_count + 1)) ;;
        esac
        if [[ -n $detail ]]; then
            printf '  %-24s %-14s — %s\n' "$check" "$status" "$detail"
        else
            printf '  %-24s %s\n' "$check" "$status"
        fi
    fi
}

install_lynis() (
    command -v lynis >/dev/null && exit 0
    umask 022
    info 'Installing Lynis from the Ubuntu package repository…' >&2
    apt-get update >&2 &&
        DEBIAN_FRONTEND=noninteractive apt-get install -y --no-remove --no-install-recommends lynis >&2 ||
        exit 1
    command -v lynis >/dev/null
)

install_docker_bench() (
    local version=v1.6.1 install_dir=/opt/docker-bench-security wrapper=/usr/local/bin/docker-bench-security.sh tmp
    command -v docker-bench-security.sh >/dev/null && exit 0
    command -v curl >/dev/null && command -v tar >/dev/null || {
        warn 'docker-bench-security installation requires curl and tar.' >&2
        exit 1
    }
    umask 022
    info "Installing docker-bench-security ${version}…" >&2
    tmp=$(mktemp -d) || exit 1
    trap 'rm -rf -- "$tmp"' EXIT
    mkdir -p -- "$tmp/extract" || exit 1
    curl -fsSL --proto '=https' --proto-redir '=https' --max-time 120 \
        "https://github.com/docker/docker-bench-security/archive/refs/tags/${version}.tar.gz" \
        -o "$tmp/archive.tar.gz" || exit 1
    tar -xzf "$tmp/archive.tar.gz" --strip-components=1 -C "$tmp/extract" || exit 1
    [[ -f $tmp/extract/docker-bench-security.sh ]] || exit 1
    chmod 0755 "$tmp/extract" "$tmp/extract/docker-bench-security.sh" || exit 1
    rm -rf -- "$install_dir" || exit 1
    mv -- "$tmp/extract" "$install_dir" || exit 1
    install -d -m 0755 "$(dirname -- "$wrapper")" || exit 1
    # Upstream resolves functions/ and tests/ relative to the current directory.
    cat > "$wrapper" <<EOF || exit 1
#!/bin/sh
set -eu
cd "$install_dir"
exec bash ./docker-bench-security.sh "\$@"
EOF
    chmod 0755 "$wrapper" || exit 1
    command -v docker-bench-security.sh >/dev/null
)

print_lynis_summary() {
    local report=$1 index tests warnings suggestions
    [[ -f $report ]] || return 0
    index=$(awk -F= '$1 == "hardening_index" { print $2; exit }' "$report")
    # Real Lynis reports list pipe-delimited test IDs; count them instead of dumping the full list.
    tests=$(awk -F= '
        $1 == "tests_executed" {
            val = $2
            if (val ~ /^[0-9]+$/) { print val; exit }
            n = split(val, parts, "|")
            count = 0
            for (i = 1; i <= n; i++) if (parts[i] != "") count++
            print count
            exit
        }
    ' "$report")
    warnings=$(grep -c '^warning\[\]=' "$report" || true)
    suggestions=$(grep -c '^suggestion\[\]=' "$report" || true)
    printf '\nLynis summary (%s):\n' "$report"
    [[ -z $index ]] || printf '  • Hardening index: %s\n' "$index"
    [[ -z $tests ]] || printf '  • Tests performed: %s\n' "$tests"
    printf '  • Warnings: %s | Suggestions: %s\n' "$warnings" "$suggestions"
    if (( warnings > 0 )); then
        printf '  • Warnings reported:\n'
        awk -F'[=|]' '/^warning\[\]=/ { print "    - " $2 ": " $3 }' "$report" | head -n 10
        if (( warnings > 10 )); then
            printf '    ... (%d more in %s)\n' "$((warnings - 10))" "$report"
        fi
    fi
}

audit_lynis() {
    local status=0 report=/var/log/lynis-report.dat
    if ! command -v lynis >/dev/null; then
        if [[ $format == prometheus ]]; then
            lynis_missing=1
            audit_result lynis missing 'Not installed (install with: sudo apt-get install -y lynis)'
            return
        fi
        if ! install_lynis; then
            lynis_missing=1
            audit_result lynis error 'Failed to install Lynis automatically'
            return 1
        fi
    fi
    lynis audit system --quick --report-file "$report" >&2 || status=$?
    case $status in
        0|78)
            lynis_report_file=$report
            if (( status == 78 )) || grep -Fq 'warning[]=' "$report"; then
                audit_result lynis warning "Review warnings and suggestions in $report"
            else
                audit_result lynis completed "No warnings reported ($report)"
            fi
            ;;
        *)
            audit_result lynis error "Lynis failed with exit status $status"
            return 1
            ;;
    esac
}

audit_docker_bench() {
    local bench
    if ! command -v docker >/dev/null; then
        audit_result docker_bench not_applicable 'Docker is not installed'
        return
    fi
    if ! bench=$(command -v docker-bench-security.sh); then
        if [[ $format == prometheus ]]; then
            audit_result docker_bench missing 'docker-bench-security.sh is not installed'
            return
        fi
        if ! install_docker_bench || ! bench=$(command -v docker-bench-security.sh); then
            audit_result docker_bench error 'Failed to install docker-bench-security.sh automatically'
            return 1
        fi
    fi
    if env -u DOCKER_CONTEXT -u DOCKER_HOST -u DOCKER_TLS_VERIFY -u DOCKER_CERT_PATH \
        "$bench" -l "$report_dir/docker-bench" >&2; then
        audit_result docker_bench completed "Report saved under $report_dir/docker-bench"
    else
        audit_result docker_bench error 'Docker Bench scan failed'
        return 1
    fi
}

audit_netbird() {
    local profile status
    local -a config connection
    if ! command -v netbird >/dev/null; then
        audit_result netbird missing 'Not installed (optional; install with dist/netbird.sh)'
        return
    fi
    if ! profile=$(netbird_profile_settings) || ! status=$(netbird_status); then
        audit_result netbird error 'Could not read NetBird profile or daemon status'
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
        audit_result netbird pass 'Connected with split DNS and firewall enabled'
    else
        audit_result netbird warning 'Check NetBird connection, firewall, or split DNS settings'
    fi
}

audit_testpress_firewall() {
    local port=$1 rules groups home
    if ! command -v ufw >/dev/null; then
        audit_result ufw missing 'UFW is not installed'
    elif ! rules=$(LC_ALL=C ufw status); then
        audit_result ufw error 'Could not read UFW status'
        return 1
    elif grep -Fxq 'Status: active' <<< "$rules" && grep -Fxq 'IPV6=yes' /etc/default/ufw &&
        systemctl is-enabled --quiet ufw.service && (require_ufw_ownership) 2>/dev/null; then
        audit_result ufw pass 'Active, boot-enabled, IPv6 enabled'
    else
        audit_result ufw warning 'UFW should be active, boot-enabled, IPv6 enabled, without standalone nftables'
    fi

    if grep -Fxq 'Status: active' <<< "${rules:-}" && ufw_has_ssh_allow "$rules" "$warpgate_source" "$port"; then
        audit_result warpgate_ssh_allow pass "TCP/$port allowed from $warpgate_source"
    else
        audit_result warpgate_ssh_allow warning "Missing TCP/$port allow rule from $warpgate_source"
    fi
    if groups=$(id -nG ubuntu 2>/dev/null) && [[ " $groups " == *' sudo '* ]] &&
        home=$(getent passwd ubuntu | cut -d: -f6) && [[ $home == /* && $home != / ]] &&
        runuser -u ubuntu -- grep -Fxq -- "from=\"$warpgate_source\" $warpgate_key warpgate" \
            "$home/.ssh/authorized_keys" 2>/dev/null; then
        audit_result warpgate_account_key pass 'ubuntu has sudo and restricted Warpgate key'
    else
        audit_result warpgate_account_key warning 'Verify ubuntu sudo membership and Warpgate authorized_keys entry'
    fi
    if command -v ufw >/dev/null && node_exporter_firewall_ready 65.21.236.56; then
        audit_result monitoring_firewall pass 'TCP/9100 restricted to 65.21.236.56'
    else
        audit_result monitoring_firewall warning 'TCP/9100 monitoring rules are missing or out of order'
    fi
}

security_audit() (
    local format=$1 port=$2 show_harden_hint=${3:-1} report_dir=/var/log/server-bootstrap-audit failed=0
    local pass_count=0 warn_count=0 missing_count=0 error_count=0
    local lynis_missing=0 lynis_report_file=
    require_root
    valid_port "$port" || fail 'Invalid SSH port.'
    umask 077
    install -d -m 0700 "$report_dir" || fail 'Could not prepare the audit report directory.'
    exec 4>"$report_dir/lock"
    flock -n 4 || fail 'Another security audit is running.'

    if [[ $format == prometheus ]]; then
        printf '# HELP server_bootstrap_security_audit Latest result of a server security check.\n'
        printf '# TYPE server_bootstrap_security_audit gauge\n'
    else
        header 'Security audit'
    fi
    audit_lynis || failed=1
    audit_docker_bench || failed=1
    audit_testpress_firewall "$port" || failed=1
    audit_netbird || failed=1
    if [[ $format != prometheus ]]; then
        if [[ -n $lynis_report_file ]]; then
            print_lynis_summary "$lynis_report_file"
        fi
        printf '\nSummary:\n'
        printf '  • Passed: %d | Warnings: %d | Missing: %d | Errors: %d\n' \
            "$pass_count" "$warn_count" "$missing_count" "$error_count"
        if (( lynis_missing )); then
            printf '  • Lynis did not run because it is not installed.\n'
            printf '    Install it with: sudo apt-get install -y lynis\n'
            printf '    Then re-run:     sudo dist/security-audit.sh\n'
        elif (( warn_count > 0 && show_harden_hint )); then
            printf '\nHarden (checks SSH allow rules and mapped Lynis fixes; unmapped findings stay advisory):\n'
            printf '  curl -fsSL https://raw.githubusercontent.com/testpress/server-bootstrap/main/dist/bootstrap.sh | sudo bash -s -- --harden\n'
        fi
    fi
    return "$failed"
)
