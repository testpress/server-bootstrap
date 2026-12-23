#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."

source <(sed '$d' dist/bootstrap.sh)
state_dir=$(mktemp -d)
work=$state_dir/work
mkdir -p "$work"
trap 'rm -rf -- "$state_dir"' EXIT

header() { :; }
info() { printf 'info: %s\n' "$1"; }
success() { printf 'success: %s\n' "$1"; }
warn() { printf 'warn: %s\n' "$1"; }
open_terminal() { exec 3>/dev/null 7<"$work/input"; }
read() {
    case ${!#} in
        answer) builtin read "$@" <&7 ;;
        *) builtin read "$@" ;;
    esac
}

managed=$work/var/lib/server-bootstrap
dropin=$work/etc/systemd/resolved.conf.d/99-server-bootstrap-netbird.conf
mkdir -p -- "$managed" "$work/etc/systemd/resolved.conf.d"
printf 'x\n' >"$dropin"
chmod 700 "$managed"
chmod 600 "$dropin"
# Avoid requiring root; verify mode/ownership checks via mocked stat/chown.
chown() { return 0; }
_mock_dropin=$dropin
netbird_resolved_dropin() { printf '%s\n' "$_mock_dropin"; }
real_stat=$(command -v stat)
stat() {
    local path=""
    if [[ $1 == -c ]]; then
        if [[ ${3:-} == "--" ]]; then path=${4:-}; else path=${3:-}; fi
    fi
    if [[ $1 == -c && ( $path == "$managed" || $path == "$_mock_dropin" ) ]]; then
        case $2 in
            %U) printf 'root\n' ;;
            %G) printf 'root\n' ;;
            %a) "$real_stat" -c %a -- "$path" ;;
            %Y) "$real_stat" -c %Y -- "$path" ;;
            *) "$real_stat" "$@" ;;
        esac
    else
        "$real_stat" "$@"
    fi
}

# Mock lynis: reports FILE-7524 when either managed path is noncompliant.
lynis() {
    if [[ $1 == audit && $2 == system ]]; then
        local report
        for ((i=1;i<=$#;i++)); do
            if [[ ${!i} == --report-file ]]; then ((i++)); report=${!i}; fi
        done
        mkdir -p -- "$(dirname -- "$report")"
        if { [[ -e "$managed" && $(stat -c %a -- "$managed") != 700 ]]; } || \
           { [[ -e "$dropin" && $(stat -c %a -- "$dropin") != 644 ]]; }; then
            printf 'suggestion[]=FILE-7524|Consider restricting file permissions|\n' >"$report"
        else
            : >"$report"
        fi
        return 0
    fi
    return 1
}

# Applicable finding + confirmation applies only mapped managed fix.
state_dir=$managed
LYNIS_REPORT=$work/lynis-report.dat
printf 'y\n' >"$work/input"
output=$(lynis_remediation 2>&1) || { printf '%s\n' "$output"; exit 1; }
printf '%s\n' "$output" | grep -Fq 'FILE-7524'
printf '%s\n' "$output" | grep -Fq "$dropin"
[[ $(stat -c %a -- "$dropin") == 644 ]]
printf '%s\n' "$output" | grep -Fq 'cleared'

# Already-compliant host: no changes planned.
chmod 644 "$dropin"
printf 'y\n' >"$work/input"
output=$(lynis_remediation 2>&1) || { printf '%s\n' "$output"; exit 1; }
printf '%s\n' "$output" | grep -Fq 'No mapped Lynis findings require changes'

# Unknown finding is advisory (unmapped ID).
lynis() {
    local report
    for ((i=1;i<=$#;i++)); do
        if [[ ${!i} == --report-file ]]; then ((i++)); report=${!i}; fi
    done
    printf 'suggestion[]=ZZZZ-9999|Unknown|\n' >"$report"
    return 0
}
chmod 600 "$dropin"
printf 'y\n' >"$work/input"
output=$(lynis_remediation 2>&1) || { printf '%s\n' "$output"; exit 1; }
printf '%s\n' "$output" | grep -Fq 'No mapped Lynis findings require changes'
[[ $(stat -c %a -- "$dropin") == 600 ]]

# Declined confirmation.
lynis() {
    local report
    for ((i=1;i<=$#;i++)); do
        if [[ ${!i} == --report-file ]]; then ((i++)); report=${!i}; fi
    done
    printf 'suggestion[]=FILE-7524|Consider restricting file permissions|\n' >"$report"
    return 0
}
printf 'n\n' >"$work/input"
if output=$(lynis_remediation 2>&1); then printf '%s\n' "$output"; exit 1; fi
printf '%s\n' "$output" | grep -Fq 'declined'
[[ $(stat -c %a -- "$dropin") == 600 ]]

# Failed / stale scan.
lynis() { return 1; }
if output=$(lynis_remediation 2>&1); then printf '%s\n' "$output"; exit 1; fi
printf '%s\n' "$output" | grep -Fq 'scan failed'

lynis() {
    local report
    for ((i=1;i<=$#;i++)); do
        if [[ ${!i} == --report-file ]]; then ((i++)); report=${!i}; fi
    done
    printf 'old\n' >"$report"
    touch -t 200001010000 -- "$report"
    return 0
}
if output=$(lynis_remediation 2>&1); then printf '%s\n' "$output"; exit 1; fi
printf '%s\n' "$output" | grep -Fq 'not from the current scan'

# Missing lynis.
lynis() { :; }
command() {
    if [[ $1 == -v && $2 == lynis ]]; then return 1; fi
    builtin command "$@"
}
if output=$(lynis_remediation 2>&1); then printf '%s\n' "$output"; exit 1; fi
printf '%s\n' "$output" | grep -Fq 'not installed'
unset -f command

# Apply failure.
lynis() {
    local report
    for ((i=1;i<=$#;i++)); do
        if [[ ${!i} == --report-file ]]; then ((i++)); report=${!i}; fi
    done
    printf 'suggestion[]=FILE-7524|Consider restricting file permissions|\n' >"$report"
    return 0
}
chmod() { return 1; }
printf 'y\n' >"$work/input"
if output=$(lynis_remediation 2>&1); then printf '%s\n' "$output"; exit 1; fi
printf '%s\n' "$output" | grep -Fq 'Failed to apply'

printf 'Lynis remediation checks passed.\n'
