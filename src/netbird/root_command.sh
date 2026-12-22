require_root
lock_bootstrap
if [[ -n ${args[--rollback-dns]:-} ]]; then
    restore_netbird_resolver
else
    netbird_setup
fi
