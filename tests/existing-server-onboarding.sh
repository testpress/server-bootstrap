#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."

source <(sed '$d' dist/bootstrap.sh)
initialize
state_dir=$(mktemp -d)
trap 'rm -rf -- "$state_dir"' EXIT

header() { :; }
info() { printf 'info: %s\n' "$1"; }
success() { printf 'success: %s\n' "$1"; }
warn() { printf 'warn: %s\n' "$1"; }

work=$state_dir/work
mkdir -p "$work"
open_terminal() { exec 3>"$work/tty" 7<"$work/input"; }
read() {
    case ${!#} in
        answer|line|password|confirmation|selection|source_spec) builtin read "$@" <&7 ;;
        *) builtin read "$@" ;;
    esac
}

# ---------- Account setup with existing hari admin ----------
accounts=hari
hari_groups='hari sudo'
ubuntu_groups=''
changes=$work/account-changes
: > "$changes"
getent() { [[ $* == 'passwd ubuntu' && $accounts == *ubuntu* ]]; }
id() { [[ $1 == -nG && $2 == ubuntu ]] && printf '%s\n' "$ubuntu_groups"; }
useradd() { printf 'useradd %s\n' "$*" >> "$changes"; }
chpasswd() { printf 'chpasswd\n' >> "$changes"; }
usermod() { printf 'usermod %s\n' "$*" >> "$changes"; }

# Existing hari admin + existing ubuntu sudo account, decline password change: preserve everything.
accounts='hari ubuntu'
ubuntu_groups='ubuntu sudo'
printf 'n\n' > "$work/input"
output=$(open_terminal; setup_ubuntu_user 3>&1)
printf '%s\n' "$output" | grep -Fq 'Change the ubuntu password? [y/N]'
printf '%s\n' "$output" | grep -Fq 'Keeping the existing ubuntu account and password.'
[[ ! -s $changes ]]

# Existing ubuntu sudo account, accept password change: run chpasswd only.
printf 'y\nnewsecret\nnewsecret\n' > "$work/input"
output=$(open_terminal; setup_ubuntu_user 3>/dev/null)
printf '%s\n' "$output" | grep -Fq 'The ubuntu password was updated.'
diff -u - "$changes" <<'EXPECTED'
chpasswd
EXPECTED
: > "$changes"

# No ubuntu account, decline creation: clean exit, no changes.
accounts=hari
ubuntu_groups=''
printf 'n\n' > "$work/input"
output=$(open_terminal; setup_ubuntu_user 3>&1)
printf '%s\n' "$output" | grep -Fq 'Ubuntu account was not created.'
[[ ! -s $changes ]]

# No ubuntu account, accept creation: prompt for password only after approval.
printf 'y\nsecret\nsecret\n' > "$work/input"
(open_terminal; setup_ubuntu_user 3>/dev/null)
diff -u - "$changes" <<'EXPECTED'
useradd --create-home --shell /bin/bash ubuntu
chpasswd
usermod --append --groups sudo ubuntu
EXPECTED

# ---------- Listener inventory and firewall planning ----------
state_dir=$work/state
mkdir -p "$state_dir"
changes=$work/firewall-changes
: > "$changes"

ss() {
    case "$*" in
        *-lntp*)
            printf '%s\n' \
                'LISTEN 0 4096 127.0.0.1:5432 0.0.0.0:* users:(("postgres",pid=100,fd=3))' \
                'LISTEN 0 128 0.0.0.0:22 0.0.0.0:* users:(("sshd",pid=1,fd=3))' \
                'LISTEN 0 4096 [::]:8080 [::]:* users:(("nginx",pid=2,fd=6))' \
                'LISTEN 0 4096 10.0.0.5:9000 0.0.0.0:* users:(("app",pid=3,fd=6))'
            ;;
        *-lnup*)
            printf '%s\n' \
                'LISTEN 0 4096 127.0.0.53%lo:53 0.0.0.0:* users:(("systemd-resolve",pid=4,fd=12))'
            ;;
        *) return 99 ;;
    esac
}

command() {
    if [[ $1 == -v && $2 == ufw ]]; then return 0; fi
    builtin command "$@"
}
systemctl() { return 1; }
grep() {
    if [[ $* == 'Fxq IPV6=yes /etc/default/ufw' ]]; then return 0; fi
    env grep "$@"
}
ufw() {
    case "$*" in
        status) printf 'Status: inactive\n' ;;
        'show added') : ;;
        *) printf 'ufw %s\n' "$*" >> "$changes" ;;
    esac
}
backup_ufw() { printf 'backup %s\n' "$*" >> "$changes"; }
apply_ufw() { printf 'apply %s\n' "$*" >> "$changes"; }
enroll_warpgate_key() { printf 'enroll %s\n' "$*" >> "$changes"; }
docker() {
    case "$1" in
        info) return 0 ;;
        ps) printf 'web\t0.0.0.0:3000->3000/tcp, 127.0.0.1:5433->5432/tcp\n' ;;
        *) return 99 ;;
    esac
}

# Inventory output distinguishes loopback, external, and Docker-published ports.
inventory=$(show_listener_inventory 3>&1)
printf '%s\n' "$inventory" | grep -Fq 'loopback'
printf '%s\n' "$inventory" | grep -Fq 'all-interfaces'
printf '%s\n' "$inventory" | grep -Fq 'nginx'
printf '%s\n' "$inventory" | grep -Fq 'Docker-published ports'
printf '%s\n' "$inventory" | grep -Fq 'web'

# Declining firewall plan leaves UFW untouched.
printf '\n\nn\n' > "$work/input"
if (open_terminal; stage_ssh 192.0.2.15 10.0.0.2 22 'Test') >/dev/null 2>&1; then
    printf 'Expected declined firewall plan to fail\n' >&2
    exit 1
fi
[[ ! -s $changes ]]

# Accept plan: SSH + selected services, deduped rules, backup and rules before enabling.
printf '192.0.2.0/24\n192.0.2.0/24\ninvalid-ip\n\n8080/tcp\n203.0.113.0/24\nany\n53/udp\n192.0.2.15\nany\n\na\n443/tcp\n198.51.100.0/24\n\n\ny\n' > "$work/input"
(open_terminal; stage_ssh 192.0.2.15 10.0.0.2 22 'Test') > "$work/tty"
env grep -Fq 'Only the rules below will be allowed' "$work/tty"
env grep -Fq 'TCP  22    from 46.62.209.94' "$work/tty"
env grep -Fq 'unrestricted' "$work/tty"
diff -u - "$changes" <<'EXPECTED'
enroll 46.62.209.94 ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOxlcrk0KFA5BRfjzspFZ4dq8fJ7eB/LUUZu2n/qEJiM
backup before-setup
apply default deny incoming
apply default allow outgoing
apply allow from 46.62.209.94 to any port 22 proto tcp comment server-bootstrap-warpgate
apply allow from 192.0.2.0/24 to any port 22 proto tcp comment server-bootstrap-ssh-allow
apply allow from 192.0.2.15 to any port 22 proto tcp comment server-bootstrap-temporary
apply allow from 0.0.0.0/0 to any port 8080 proto tcp comment server-bootstrap-service
apply allow from ::/0 to any port 8080 proto tcp comment server-bootstrap-service
apply allow from 0.0.0.0/0 to any port 53 proto udp comment server-bootstrap-service
apply allow from ::/0 to any port 53 proto udp comment server-bootstrap-service
apply allow from 198.51.100.0/24 to any port 443 proto tcp comment server-bootstrap-service
apply --force enable
EXPECTED

# Existing UFW policy and standalone nftables are still refused.
: > "$changes"
ufw() {
    case "$*" in
        status) printf 'Status: active\n22/tcp ALLOW IN %s\n' "$warpgate_source" ;;
        'show added') : ;;
        *) printf 'ufw %s\n' "$*" >> "$changes" ;;
    esac
}
printf '\n\nn\n' > "$work/input"
if (open_terminal; stage_ssh 192.0.2.15 10.0.0.2 22 'Test') >/dev/null; then
    printf 'Expected existing UFW policy to be refused\n' >&2
    exit 1
fi
[[ ! -s $changes ]]

ufw() {
    case "$*" in
        status) printf 'Status: inactive\n' ;;
        'show added') : ;;
        *) printf 'ufw %s\n' "$*" >> "$changes" ;;
    esac
}
systemctl() { [[ $* == *nftables.service* ]]; }
if (open_terminal; stage_ssh 192.0.2.15 10.0.0.2 22 'Test') >/dev/null; then
    printf 'Expected standalone nftables to be refused\n' >&2
    exit 1
fi
[[ ! -s $changes ]]

# Optional hardening lists what it would do before running lynis_remediation.
remediation_ran=0
lynis_remediation() { remediation_ran=1; }
printf 'n\n' > "$work/input"
output=$(open_terminal; offer_hardening 3>&1)
printf '%s\n' "$output" | grep -Fq 'FILE-7524'
printf '%s\n' "$output" | grep -Fq 'Run hardening now? [y/N]'
(( remediation_ran == 0 ))

printf 'y\n' > "$work/input"
(open_terminal; offer_hardening 3>/dev/null)
(( remediation_ran == 0 )) # subshell
remediation_ran=0
hardening_ran=0
exec 3>"$work/tty" 7<"$work/input"
offer_hardening
(( remediation_ran == 1 && hardening_ran == 1 ))

# Re-running bootstrap --setup on a completed server prints a verification summary and exits 0.
printf '%s\n' "$warpgate_source" 192.0.2.15 22 10.0.0.2 > "$state_dir/completed"
printf '%s\n' hostname-configured ubuntu-sudo-ready warpgate-key-enrolled ufw-staged ssh-finalized > "$state_dir/steps.log"
require_root() { :; }
lock_bootstrap() { :; }
header() { printf '%s\n' "$1"; }
hostnamectl() { printf 'fermion-action-server-3\n'; }
audit_testpress_firewall() {
    audit_result ufw pass 'Active, boot-enabled, IPv6 enabled'
    audit_result warpgate_ssh_allow pass "TCP/$1 allowed from $warpgate_source"
    audit_result warpgate_account_key pass 'ubuntu has sudo and restricted Warpgate key'
    audit_result monitoring_firewall pass 'TCP/9100 restricted to 65.21.236.56'
}
audit_netbird() {
    audit_result netbird missing 'Not installed (optional; install with dist/netbird.sh)'
}
run_with_sudo() { printf '%s\n' "$*" > "$work/sudo-args"; }
bootstrap --setup ''
grep -Fq 'show_completed_summary' "$work/sudo-args"
output=$(show_completed_summary)
grep -Fq 'Server setup is already complete' <<< "$output"
grep -Fq 'ufw' <<< "$output"
grep -Fq 'warpgate_account_key' <<< "$output"
grep -Fq 'Checks: 4 passed | 0 warnings | 1 missing | 0 errors' <<< "$output"
grep -Fq 'Hostname: fermion-action-server-3' <<< "$output"
grep -Fq 'ssh-finalized' <<< "$output"
grep -Fq 'sudo dist/bootstrap.sh --audit' <<< "$output"

# read_service_allow_rules tells the user up front that allowed sources are requested after each port.
printf '\n' > "$work/input"
services=()
prompt_out=$(open_terminal; read_service_allow_rules services 3>&1)
grep -Fq 'allowed source IPs/CIDRs' <<< "$prompt_out"

# ufw_is_pristine distinguishes pristine UFW from active or rule-bearing inactive UFW.
systemctl() { return 1; }
ufw() {
    case "$*" in
        status) printf 'Status: inactive\n' ;;
        'show added') : ;;
    esac
}
ufw_is_pristine
ufw() {
    case "$*" in
        status) printf 'Status: active\n22/tcp ALLOW Anywhere\n' ;;
        'show added') printf 'ufw allow 22/tcp\n' ;;
    esac
}
! ufw_is_pristine
ufw() {
    case "$*" in
        status) printf 'Status: inactive\n' ;;
        'show added') printf 'ufw allow 80/tcp\n' ;;
    esac
}
! ufw_is_pristine

# stage_ssh_existing_ufw preserves existing active UFW rules, warns on broad SSH, and writes empty temp source.
: > "$changes"
ssh-keygen() { return 0; }
ufw() {
    case "$*" in
        status) printf 'Status: active\n80/tcp ALLOW Anywhere\n22/tcp ALLOW Anywhere\n' ;;
        'status verbose') printf 'Default: deny (incoming), allow (outgoing), disabled (routed)\n' ;;
        'status numbered') printf '[ 1] 80/tcp ALLOW IN Anywhere\n[ 2] 22/tcp ALLOW IN Anywhere\n' ;;
        *) printf 'ufw %s\n' "$*" >> "$changes" ;;
    esac
}
# Declining leaves UFW and key untouched.
printf 'n\n' > "$work/input"
if (open_terminal; stage_ssh_existing_ufw 10.0.0.2 22 'Test') >/dev/null 2>&1; then
    printf 'Expected declined existing-UFW setup to fail\n' >&2
    exit 1
fi
[[ ! -s $changes ]]
grep -Fq 'A broad existing allow rule covers TCP/22' "$work/tty"

# Accepting enrolls Warpgate key, backs up UFW, appends only Warpgate SSH rule, and leaves temp source empty.
printf 'y\n' > "$work/input"
(open_terminal; stage_ssh_existing_ufw 10.0.0.2 22 'Test') >/dev/null
diff -u - "$changes" <<EXPECTED
enroll $warpgate_source $warpgate_key
backup before-setup
apply allow from $warpgate_source to any port 22 proto tcp comment server-bootstrap-warpgate
EXPECTED
mapfile -t pending_lines < "$state_dir/pending"
[[ ${pending_lines[0]} == "$warpgate_source" && -z ${pending_lines[1]} && ${pending_lines[2]} == 22 && ${pending_lines[3]} == 10.0.0.2 ]]

# When Warpgate SSH rule already exists on active UFW, no backup or UFW mutation occurs.
: > "$changes"
ufw() {
    case "$*" in
        status) printf 'Status: active\n22/tcp ALLOW %s # server-bootstrap-warpgate\n' "$warpgate_source" ;;
        'status verbose') printf 'Default: deny (incoming), allow (outgoing), disabled (routed)\n' ;;
        'status numbered') printf '[ 1] 22/tcp ALLOW IN %s # server-bootstrap-warpgate\n' "$warpgate_source" ;;
        *) printf 'ufw %s\n' "$*" >> "$changes" ;;
    esac
}
printf 'y\n' > "$work/input"
(open_terminal; stage_ssh_existing_ufw 10.0.0.2 22 'Test') >/dev/null
grep -Fq 'no firewall rule change needed' "$work/tty"
diff -u - "$changes" <<EXPECTED
enroll $warpgate_source $warpgate_key
EXPECTED

# On inactive UFW with saved rules, Warpgate rule is added without enabling UFW.
: > "$changes"
ufw() {
    case "$*" in
        status) printf 'Status: inactive\n' ;;
        'show added') printf 'ufw allow 80/tcp\n' ;;
        *) printf 'ufw %s\n' "$*" >> "$changes" ;;
    esac
}
printf 'y\n' > "$work/input"
(open_terminal; stage_ssh_existing_ufw 10.0.0.2 22 'Test') >/dev/null
grep -Fq 'remain inactive until you enable it' "$work/tty"
diff -u - "$changes" <<EXPECTED
enroll $warpgate_source $warpgate_key
backup before-setup
apply allow from $warpgate_source to any port 22 proto tcp comment server-bootstrap-warpgate
EXPECTED

# print_warpgate_setup waits for Enter before showing the finalize command.
printf '%s\n' "$warpgate_source" 192.0.2.15 22 10.0.0.2 > "$state_dir/pending"
ssh-keygen() { printf '256 SHA256:testfingerprint comment\n'; }
read() {
    case ${!#} in
        _) builtin read "$@" <&7 ;;
        *) builtin read "$@" ;;
    esac
}
: > "$work/input"
output=$(open_terminal; print_warpgate_setup 'Create target' dist/bootstrap.sh)
grep -Fq 'Target IPv4' <<< "$output"
! grep -Fq -- '--finalize-ssh' <<< "$output"
grep -Fq 'Setup is saved.' <<< "$output"

printf '\n' > "$work/input"
output=$(open_terminal; print_warpgate_setup 'Create target' dist/bootstrap.sh)
grep -Fq 'NEXT: Run finalization from Warpgate' <<< "$output"
grep -Fq 'ssh -p 2222' <<< "$output"
grep -Fq 'dist/bootstrap.sh | bash -s -- --finalize-ssh' <<< "$output"

printf 'Existing server onboarding checks passed.\n'
