#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."

source <(sed '$d' dist/bootstrap.sh)
initialize
state_dir=$(mktemp -d)
trap 'rm -rf -- "$state_dir"' EXIT

header() { :; }
getent() { [[ $* == 'passwd ubuntu' ]]; }
id() { printf 'ubuntu sudo\n'; }
useradd() { return 99; }
chpasswd() { return 99; }
usermod() { return 99; }
printf 'n\n' > "$state_dir/input"
(exec 3>/dev/null 7<"$state_dir/input"; read() { case ${!#} in answer) builtin read "$@" <&7 ;; *) builtin read "$@" ;; esac; }; setup_ubuntu_user) | grep -Fq 'Keeping the existing ubuntu account and password.'

command() {
    if [[ $* == '-v ufw' ]]; then return 0; fi
    builtin command "$@"
}
systemctl() { return 1; }
ufw() {
    [[ $* == status ]] || return 99
    printf 'Status: active\n22/tcp ALLOW IN %s\n' "$warpgate_source"
}
open_terminal() { exec 3>/dev/null 7<"$state_dir/input"; }
read() {
    case ${!#} in
        answer|line) builtin read "$@" <&7 ;;
        *) builtin read "$@" ;;
    esac
}
backup_ufw() { printf 'backup %s\n' "$*" >> "$state_dir/changes"; }
apply_ufw() { printf '%s\n' "$*" >> "$state_dir/changes"; }

printf '\n\n' > "$state_dir/input"
(harden_ssh) | grep -Fq 'already exist'
[[ ! -e $state_dir/changes ]]

printf '\n192.0.2.0/24\n\nn\n' > "$state_dir/input"
if (harden_ssh) 2>/dev/null; then exit 1; fi
[[ ! -e $state_dir/changes ]]

printf '\n0.0.0.0/0\n' > "$state_dir/input"
if (harden_ssh) 2>/dev/null; then exit 1; fi
[[ ! -e $state_dir/changes ]]

printf '\n192.0.2.0/24\n192.0.2.0/24\n\ny\n' > "$state_dir/input"
(harden_ssh) | grep -Fq 'verify SSH'
diff -u - "$state_dir/changes" <<'EXPECTED'
backup before-harden
allow from 192.0.2.0/24 to any port 22 proto tcp comment server-bootstrap-ssh-allow
EXPECTED

printf '%s\n' warpgate-key-enrolled ufw-staged > "$state_dir/steps.log"
printf '%s\n' "$warpgate_source" 192.0.2.15 22 10.0.0.2 > "$state_dir/pending"
: > "$state_dir/changes"
show_rule() {
    printf '[ 1] 22/tcp ALLOW IN 192.0.2.15 # %s\n' "$rule_comment"
}
ufw() {
    case "$*" in
        'status numbered') show_rule ;;
        'status verbose') printf 'Default: deny (incoming), allow (outgoing), disabled (routed)\n' ;;
        *) return 99 ;;
    esac
}
printf 'y\n' > "$state_dir/input"
rule_comment=server-bootstrap-temporary
if (open_terminal; SUDO_USER=ubuntu finalize_ssh '192.0.2.15 50100 10.0.0.2 22') 2>/dev/null; then exit 1; fi
[[ ! -s $state_dir/changes && -f $state_dir/pending ]]

printf '\n' > "$state_dir/input"
if (open_terminal; SUDO_USER=ubuntu finalize_ssh "$warpgate_source 50100 10.0.0.2 22") >/dev/null 2>&1; then exit 1; fi
[[ ! -s $state_dir/changes && -f $state_dir/pending ]]

printf 'y\n' > "$state_dir/input"
rule_comment=existing-rule
output=$(open_terminal; SUDO_USER=ubuntu finalize_ssh "$warpgate_source 50100 10.0.0.2 22")
grep -Fq 'Default: deny (incoming)' <<< "$output"
grep -Fq 'All other incoming traffic is denied' <<< "$output"
[[ ! -s $state_dir/changes && -f $state_dir/completed ]]

mv -- "$state_dir/completed" "$state_dir/pending"
rule_comment=server-bootstrap-temporary
(open_terminal; SUDO_USER=ubuntu finalize_ssh "$warpgate_source 50100 10.0.0.2 22") >/dev/null
diff -u - "$state_dir/changes" <<'EXPECTED'
backup before-finalize
--force delete allow from 192.0.2.15 to any port 22 proto tcp
EXPECTED

format=prometheus
lynis() { return "$scan_status"; }
scan_status=78
audit_lynis | grep -Fxq 'server_bootstrap_security_audit{check="lynis",status="warning"} 1'
scan_status=1
if audit_lynis > "$state_dir/audit"; then exit 1; fi
grep -Fxq 'server_bootstrap_security_audit{check="lynis",status="error"} 1' "$state_dir/audit"

# ufw_has_ssh_allow accepts both `ufw status` (ALLOW) and `ufw status verbose/numbered` (ALLOW IN).
ufw_has_ssh_allow "22/tcp                     ALLOW       $warpgate_source # server-bootstrap-warpgate" "$warpgate_source" 22
ufw_has_ssh_allow "22/tcp                     ALLOW IN    $warpgate_source # server-bootstrap-warpgate" "$warpgate_source" 22
! ufw_has_ssh_allow "22/tcp                     ALLOW       192.0.2.15" "$warpgate_source" 22

# Lynis summary extracts counts and warnings from a report file.
cat > "$state_dir/lynis-report.dat" <<'EOF'
hardening_index=67
tests_executed=245
warning[]=FILE-7524|Consider restricting file permissions|
suggestion[]=SSH-7408|Consider hardening SSH configuration|
EOF
summary=$(print_lynis_summary "$state_dir/lynis-report.dat")
grep -Fq 'Hardening index: 67' <<< "$summary"
grep -Fq 'Tests performed: 245' <<< "$summary"
grep -Fq 'Warnings: 1 | Suggestions: 1' <<< "$summary"
grep -Fq 'FILE-7524: Consider restricting file permissions' <<< "$summary"

printf 'Security lifecycle checks passed.\n'
