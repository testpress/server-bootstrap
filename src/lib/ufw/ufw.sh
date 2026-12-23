apply_ufw() {
    local output
    if ! output=$(ufw "$@" 2>&1); then
        fail "UFW failed: $output"
    fi
}

backup_ufw() {
    local phase=$1 backup_dir
    backup_dir=$(mktemp -d "$state_dir/ufw-$phase-XXXXXX") || fail 'Could not create UFW backup directory.'
    if ! cp -a -- /etc/ufw "$backup_dir/ufw" ||
        ! cp -a -- /etc/default/ufw "$backup_dir/default.ufw" ||
        ! LC_ALL=C ufw status verbose > "$backup_dir/status.txt" ||
        ! LC_ALL=C ufw show added > "$backup_dir/configured-rules.txt" ||
        ! LC_ALL=C ufw show raw > "$backup_dir/live-rules.txt"; then
        fail "UFW backup failed. Partial backup: $backup_dir"
    fi
    printf 'UFW backup: %s\n' "$backup_dir"
}

valid_port() {
    [[ $1 =~ ^[1-9][0-9]{0,4}$ ]] && (( $1 <= 65535 ))
}
