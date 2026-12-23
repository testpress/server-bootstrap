#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."
source src/lib/core/inline.sh
source src/lib/core/output.sh
source src/lib/netbird/netbird.sh

state_dir=$(mktemp -d)
config_dir=$state_dir/config
mkdir -p "$config_dir"
trap 'rm -rf -- "$state_dir"' EXIT

write_profile() {
    local disable_firewall=$1 extra=${2:-}
    printf '%s\n' '{"name":"default"}' > "$config_dir/active_profile.json"
    python3 - "$config_dir/default.json" "$disable_firewall" "$extra" <<'PY'
import json, sys

path, disable_firewall, extra = sys.argv[1:]
settings = {
    "ManagementURL": {"Scheme": "https", "Host": "netbird.testpress.in"},
    "WgIface": "wt0",
    "Owners": ["uid:0"],
    "DisableClientRoutes": True,
    "DisableServerRoutes": True,
    "DisableDNS": False,
    "DisableFirewall": disable_firewall == "true",
    "DisableAutoConnect": False,
    "ServerSSHAllowed": False,
}
if extra:
    key, value = extra.split("=", 1)
    settings[key] = value == "true"
with open(path, "w") as handle:
    json.dump(settings, handle)
PY
}

export NETBIRD_CONFIG_DIR=$config_dir
export NETBIRD_RESOLV_CONF=$state_dir/resolv.conf
ln -s /run/systemd/resolve/stub-resolv.conf "$NETBIRD_RESOLV_CONF"

profile_state() {
    netbird_profile_settings | tail -n 1
}

write_profile false
[[ $(profile_state) == ready ]]

write_profile true
[[ $(profile_state) == firewall-disabled ]]

write_profile true DisableDNS=true
[[ $(profile_state) == different ]]

write_profile true ServerSSHAllowed=true
[[ $(profile_state) == different ]]

write_profile false DisableDNS=true
[[ $(profile_state) == different ]]

if [[ ! -r /run/systemd/resolve/stub-resolv.conf ]]; then
    printf 'Skipping netbird_setup run: /run/systemd/resolve/stub-resolv.conf is unreadable.\n'
    exit 0
fi

# Exercise netbird_setup with mocked host commands.
commands_log=$state_dir/netbird-commands.log
info() { :; }
success() { :; }
warn() { :; }
header() { :; }
command() {
    if [[ $1 == -v && ( $2 == python3 || $2 == netbird ) ]]; then return 0; fi
    builtin command "$@"
}
systemctl() { return 0; }
resolvectl() {
    if [[ ${1:-} == --cache=no && ${2:-} == --help ]]; then return 0; fi
    return 0
}
timeout() { shift; "$@"; }
getent() { return 0; }
sleep() { :; }
netbird_stub_listening() { return 0; }
netbird_upstream_dns() { printf '%s\n' '8.8.8.8'; }
netbird_default_routes() { printf '%s\n' 'default via 10.0.0.1 dev eth0'; }
netbird_dns_is_scoped() { return 0; }
netbird_status() {
    printf '%s\n' "$mock_stage" 'https://netbird.testpress.in' '100.88.1.2/16' 'ssh-disabled' 'peer.netbird.selfhosted'
}
netbird_command() {
    printf '%s\n' "$*" >> "$commands_log"
    if [[ $1 == up ]]; then
        [[ " $* " == *' --disable-firewall=false '* ]] || return 1
        write_profile false
        mock_stage=Connected
    fi
    return 0
}

# Connected peer with DisableFirewall=true must disconnect before running up --disable-firewall=false.
: > "$commands_log"
write_profile true
mock_stage=Connected
netbird_setup
grep -Fxq 'down' "$commands_log"
grep -Eq '^up .*--disable-firewall=false( |$)' "$commands_log"
[[ $(profile_state) == ready ]]
[[ $(head -n 1 "$commands_log") == down ]]

# Already-connected peer with DisableFirewall=false is left untouched.
: > "$commands_log"
write_profile false
mock_stage=Connected
netbird_setup
[[ ! -s $commands_log ]]

# Connected peer with unrelated setting differences is still refused.
: > "$commands_log"
write_profile true DisableDNS=true
mock_stage=Connected
if netbird_setup >/dev/null 2>&1; then
    printf 'Expected mismatched connected profile to fail.\n' >&2
    exit 1
fi
[[ ! -s $commands_log ]]

# Idle peer reconnects with --disable-firewall=false without disconnecting first.
: > "$commands_log"
write_profile true
mock_stage=Idle
netbird_setup
! grep -Fxq 'down' "$commands_log"
grep -Eq '^up .*--disable-firewall=false( |$)' "$commands_log"
[[ $(profile_state) == ready ]]

printf '%s\n' 'NetBird firewall handling passed.'
