state_dir=/var/lib/server-bootstrap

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

warn_finalize() {
    [[ -n ${SSH_CONNECTION:-} ]] || fail 'Run this from a fresh Warpgate SSH session.'
    open_terminal
    warn 'Sudo may prompt for the ubuntu password. Warpgate may record hidden input.' >&3
}

require_root() {
    (( EUID == 0 )) || fail 'Run this script with sudo or as root.'
    # shellcheck source=/dev/null
    . /etc/os-release
    [[ ${ID:-} == ubuntu ]] || fail 'This script requires Ubuntu.'
    getent group sudo >/dev/null || fail 'The sudo group is missing.'
}

lock_bootstrap() {
    umask 077
    install -d -m 0700 "$state_dir"
    exec 4>"$state_dir/lock"
    flock -n 4 || fail 'Another bootstrap is running.'
}

run_with_sudo() {
    local entry=$1 mode=$2 connection=$3
    shift 3
    # Send the loaded script to the privileged Bash process, with prompts on /dev/tty.
    {
        printf '%s\n' 'set +x' 'set -euo pipefail'
        printf 'TERM=%q\nNO_COLOR=%q\n' "${TERM:-}" "${NO_COLOR:-}"
        declare -p state_dir warpgate_source warpgate_key
        declare -f fail open_terminal colors_enabled paint inline_bold print_in_color cyan_bold \
            info success warn header kv_line record_step show_progress valid_ipv4 valid_port \
            read_setup_connection normalize_source_list read_ssh_sources show_listener_inventory \
            read_service_allow_rules confirm_firewall_plan require_ufw_ownership ufw_has_ssh_allow harden_ssh \
            enroll_warpgate_key apply_ufw backup_ufw ufw_is_pristine require_pristine_ufw show_existing_ufw_summary check_warpgate_keys stage_ssh stage_ssh_existing_ufw stage_ssh_cloud_firewall print_warpgate_setup \
            finalize_ssh require_root lock_bootstrap warn_finalize run_with_sudo "$entry" "$@"
        if [[ $entry == bootstrap && $mode == --setup ]]; then
            declare -f is_testpress_netbird_management netbird_command install_netbird netbird_profile_settings netbird_status \
                netbird_resolver_target netbird_stub_listening netbird_resolved_dropin netbird_resolv_conf_nameservers \
                netbird_ensure_resolved_upstreams set_netbird_resolver_link restore_netbird_resolver \
                netbird_upstream_dns netbird_default_routes netbird_reverse_zones netbird_dns_is_scoped \
                enroll_netbird verify_netbird_peer_dns netbird_setup \
                docker_on_host docker_setup node_exporter_firewall_ready node_exporter_setup \
                audit_result install_lynis install_docker_bench print_lynis_summary audit_lynis audit_docker_bench \
                audit_netbird audit_testpress_firewall security_audit \
                lynis_remediation lynis_scan lynis_report_has_test lynis_managed_file_fix lynis_plan_fixes lynis_apply_fix
        fi
        printf '%s "$@"\n' "$entry"
    } | sudo bash -s -- "$mode" "$connection"
}
