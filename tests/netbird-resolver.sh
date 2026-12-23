#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."
source src/lib/core/inline.sh
source src/lib/core/output.sh
source src/lib/netbird/netbird.sh

state_dir=$(mktemp -d)
work=$state_dir/work
mkdir -p "$work"
trap 'rm -rf -- "$state_dir"' EXIT

# Nameserver parsing ignores loopback stub entries and strips interface scopes.
cat >"$work/resolv.conf" <<'EOF'
# comment
nameserver 8.8.8.8
nameserver 1.1.1.1%eth0
nameserver 127.0.0.53
EOF
NETBIRD_RESOLV_CONF=$work/resolv.conf mapfile -t nameservers < <(NETBIRD_RESOLV_CONF=$work/resolv.conf netbird_resolv_conf_nameservers)
[[ ${#nameservers[@]} -eq 2 && ${nameservers[0]} == 8.8.8.8 && ${nameservers[1]} == 1.1.1.1 ]]

# Restore a backed-up static resolv.conf and remove a setup-created drop-in.
fake_etc=$state_dir/etc
mkdir -p "$fake_etc"
printf 'nameserver 8.8.8.8\nnameserver 1.1.1.1\n' >"$fake_etc/resolv.conf"
cp -a -- "$fake_etc/resolv.conf" "$state_dir/netbird-resolv.conf"
: >"$state_dir/netbird-resolved-dns-created"
created_dropin=$state_dir/created.conf
: >"$created_dropin"

resolvectl() { :; }
netbird_resolver_target() { printf '%s\n' /run/systemd/resolve/stub-resolv.conf; }
netbird_resolved_dropin() { printf '%s\n' "$created_dropin"; }
systemctl() { printf 'systemctl %s\n' "$*" >>"$state_dir/systemctl.log"; }
cp() {
    if [[ $1 == -a && $2 == -- && $3 == "$state_dir/netbird-resolv.conf" && $4 == /etc/resolv.conf ]]; then
        command cp -- "$3" "$fake_etc/resolv.conf.restored"
        return 0
    fi
    command cp "$@"
}
cmp() {
    if [[ $1 == -s && $2 == -- && $3 == "$state_dir/netbird-resolv.conf" && $4 == /etc/resolv.conf ]]; then
        command cmp -s -- "$3" "$fake_etc/resolv.conf"
        return
    fi
    command cmp "$@"
}

restore_netbird_resolver >/dev/null
cmp -s -- "$fake_etc/resolv.conf" "$fake_etc/resolv.conf.restored"
[[ ! -e "$created_dropin" ]]
[[ ! -e "$state_dir/netbird-resolv.conf" ]]
[[ ! -e "$state_dir/netbird-resolved-dns-created" ]]
grep -q 'restart systemd-resolved.service' "$state_dir/systemctl.log"

# Restore a saved symlink target.
rm -f -- "$state_dir/link-target"
ln -s /run/systemd/resolve/resolv.conf "$state_dir/netbird-resolv.conf"
set_netbird_resolver_link() { printf '%s\n' "$1" >"$state_dir/link-target"; }
restore_netbird_resolver >/dev/null
[[ $(<"$state_dir/link-target") == /run/systemd/resolve/resolv.conf ]]
[[ ! -e "$state_dir/netbird-resolv.conf" ]]

# Backup is idempotent: do not overwrite original backup on subsequent runs.
state_dir2=$(mktemp -d)
trap 'rm -rf -- "$state_dir" "$state_dir2"' EXIT
printf 'nameserver 1.1.1.1\n' >"$state_dir2/netbird-resolv.conf"
(
    state_dir=$state_dir2
    netbird_resolved_dropin() { printf '%s\n' "$state_dir2/no-dropin.conf"; }
    netbird_save_resolver_backup "8.8.8.8 1.1.1.1" || exit 1
    grep -q '1.1.1.1' "$state_dir2/netbird-resolv.conf"
)

printf '%s\n' 'NetBird resolver handling passed.'
