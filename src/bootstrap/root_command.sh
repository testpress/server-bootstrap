local mode
mode=$(setup_mode)
case $mode in
    --audit) security_audit text 22 ;;
    --harden)
        require_root
        lock_bootstrap
        harden_ssh
        lynis_remediation
        ;;
    *) bootstrap "$mode" "${args[ssh_connection]-${SSH_CONNECTION:-}}" ;;
esac
