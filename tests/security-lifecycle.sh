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

(
    : > "$state_dir/steps.log"
    : > "$state_dir/changes"
    check_warpgate_keys() { :; }
    enroll_warpgate_key() { printf 'enroll\n' >> "$state_dir/changes"; }
    ufw() { printf 'ufw %s\n' "$*" >> "$state_dir/changes"; return 99; }
    open_terminal
    stage_ssh_cloud_firewall 10.0.0.2 2222
    if (SUDO_USER=ubuntu finalize_ssh "$warpgate_source 50100 10.0.0.2 22") 2>/dev/null; then exit 1; fi
    [[ -f $state_dir/pending ]]
    output=$(SUDO_USER=ubuntu finalize_ssh "$warpgate_source 50100 10.0.0.2 2222")
    grep -Fq 'Warpgate SSH verification complete.' <<< "$output"
    grep -Fxq cloud "$state_dir/completed"
    [[ ! -f $state_dir/pending && $(cat "$state_dir/changes") == enroll ]]
)

format=prometheus
lynis() { return "$scan_status"; }
scan_status=78
audit_lynis | grep -Fxq 'server_bootstrap_security_audit{check="lynis",status="warning"} 1'
scan_status=1
if audit_lynis > "$state_dir/audit"; then exit 1; fi
grep -Fxq 'server_bootstrap_security_audit{check="lynis",status="error"} 1' "$state_dir/audit"

# Prometheus mode stays read-only when scanners are missing.
pass_count=0 warn_count=0 missing_count=0 error_count=0 lynis_missing=0 lynis_report_file=
report_dir=$state_dir
install_lynis() { printf 'install_lynis\n' >> "$state_dir/installs"; return 0; }
install_docker_bench() { printf 'install_docker_bench\n' >> "$state_dir/installs"; return 0; }
command() {
    case "$*" in
        '-v lynis'|'-v docker-bench-security.sh') return 1 ;;
        '-v docker') return 0 ;;
        *) builtin command "$@" ;;
    esac
}
: > "$state_dir/installs"
audit_lynis | grep -Fxq 'server_bootstrap_security_audit{check="lynis",status="missing"} 1'
audit_docker_bench | grep -Fxq 'server_bootstrap_security_audit{check="docker_bench",status="missing"} 1'
[[ ! -s $state_dir/installs ]]

# Text mode auto-installs missing Lynis and Docker Bench (when Docker is installed).
format=text
mock_bin=$(mktemp -d)
trap 'rm -rf -- "$state_dir" "$mock_bin"' EXIT
install_lynis() {
    printf 'install_lynis\n' >> "$state_dir/installs"
    cat > "$mock_bin/lynis" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
    chmod 0755 "$mock_bin/lynis"
}
install_docker_bench() {
    printf 'install_docker_bench\n' >> "$state_dir/installs"
    cat > "$mock_bin/docker-bench-security.sh" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
    chmod 0755 "$mock_bin/docker-bench-security.sh"
}
command() {
    case "$*" in
        '-v lynis') [[ -x $mock_bin/lynis ]] && printf '%s\n' "$mock_bin/lynis" ;;
        '-v docker-bench-security.sh') [[ -x $mock_bin/docker-bench-security.sh ]] && printf '%s\n' "$mock_bin/docker-bench-security.sh" ;;
        '-v docker') return "$docker_present" ;;
        *) builtin command "$@" ;;
    esac
}
lynis() { "$mock_bin/lynis" "$@"; }

# Without Docker, docker_bench is not_applicable and install_docker_bench is not called.
: > "$state_dir/installs"
docker_present=1
output=$(audit_docker_bench)
grep -Fq 'not_applicable' <<< "$output"
[[ ! -s $state_dir/installs ]]

# With Docker present, both missing scanners are installed and executed.
docker_present=0
output=$(audit_lynis; audit_docker_bench)
grep -Fq 'lynis' <<< "$output" && grep -Fq 'completed' <<< "$output"
grep -Fq 'docker_bench' <<< "$output"
diff -u - "$state_dir/installs" <<'EXPECTED'
install_lynis
install_docker_bench
EXPECTED

# Install failures report error instead of silently passing.
rm -f -- "$mock_bin/lynis" "$mock_bin/docker-bench-security.sh"
install_lynis() { return 1; }
install_docker_bench() { return 1; }
if output=$(audit_lynis); then exit 1; fi
grep -Fq 'error' <<< "$output"
grep -Fq 'Failed to install Lynis' <<< "$output"
if output=$(audit_docker_bench); then exit 1; fi
grep -Fq 'error' <<< "$output"
grep -Fq 'Failed to install docker-bench-security.sh' <<< "$output"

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


# Real Lynis tests_executed is pipe-delimited; summarize it as a count.
cat > "$state_dir/lynis-report-list.dat" <<'EOF'
hardening_index=62
tests_executed=HRDN-7231|FILE-7524|PKGS-7392|
warning[]=PKGS-7392|Found one or more vulnerable packages.|
EOF
summary=$(print_lynis_summary "$state_dir/lynis-report-list.dat")
grep -Fq 'Tests performed: 3' <<< "$summary"
! grep -Fq 'HRDN-7231' <<< "$summary"

# Text-mode security_audit prints the --harden command after Summary when warnings exist.
require_root() { :; }
audit_lynis() { audit_result lynis warning 'Review warnings'; }
audit_docker_bench() { audit_result docker_bench not_applicable 'Docker is not installed'; }
audit_testpress_firewall() { audit_result ufw pass 'Active'; }
audit_netbird() { audit_result netbird missing 'Not installed'; }
# Run security_audit with a temp report directory since /var/log requires root.
eval "$(declare -f security_audit | sed "s|/var/log/server-bootstrap-audit|$state_dir|")"
output=$(security_audit text 22)
grep -Fq 'curl -fsSL https://raw.githubusercontent.com/testpress/server-bootstrap/main/dist/bootstrap.sh | sudo bash -s -- --harden' <<< "$output"
output=$(security_audit text 22 0)
! grep -Fq -- '--harden' <<< "$output"

# --harden re-runs security_audit using the SSH port configured in harden_ssh and hides the --harden hint.
declare -A args=(['--harden']=1)
lock_bootstrap() { :; }
harden_ssh() { harden_ssh_port=2222; }
lynis_remediation() { return 1; }
security_audit() { printf '%s %s\n' "$2" "${3:-}" > "$state_dir/audited-port"; return 0; }
if output=$(root_command); then exit 1; fi
[[ $(<"$state_dir/audited-port") == '2222 0' ]]
grep -Fq 'Re-running security audit after hardening' <<< "$output"

printf 'Security lifecycle checks passed.\n'
