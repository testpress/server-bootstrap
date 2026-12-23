require_root
lock_bootstrap

header 'Server security audit'
if ! command -v lynis >/dev/null; then
    info 'Installing Lynis from the Ubuntu package repository…'
    apt-get update &&
        DEBIAN_FRONTEND=noninteractive apt-get install -y --no-remove --no-install-recommends lynis ||
        fail 'Could not install Lynis from the Ubuntu package repository.'
fi

audit_status=0
lynis audit system --quick --report-file /var/log/lynis-report.dat || audit_status=$?
case "$audit_status" in
    0) ;;
    78) warn 'Lynis reported findings for review.' ;;
    *) fail "Lynis could not complete the audit (exit status $audit_status)." ;;
esac
success 'Audit complete. Review /var/log/lynis-report.dat for warnings and suggestions.'
