local mode
mode=$(setup_mode)
case $mode in
    --audit) security_audit text 22 ;;
    --harden)
        local harden_status=0 harden_ssh_port=22
        require_root
        lock_bootstrap
        harden_ssh
        lynis_remediation || harden_status=$?
        info 'Re-running security audit after hardening…'
        security_audit text "$harden_ssh_port" 0 || harden_status=1
        return "$harden_status"
        ;;
    *) bootstrap "$mode" "${args[ssh_connection]-${SSH_CONNECTION:-}}" ;;
esac
