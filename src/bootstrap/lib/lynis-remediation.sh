lynis_remediation() {
    local report scan_status=0 before after
    local -a plan=()
    local line test_id path current proposed impact answer

    report=${LYNIS_REPORT:-$state_dir/lynis-report.dat}
    if [[ ! -e /dev/fd/3 ]]; then
        open_terminal
    fi
    info 'Running a fresh Lynis audit for remediation planning…'
    if ! lynis_scan "$report" scan_status; then
        case $scan_status in
            missing) warn 'Lynis is not installed; skipping Lynis remediation.' ;;
            report-missing) warn 'Lynis report was not produced; skipping Lynis remediation.' ;;
            stale-report) warn 'Lynis report is not from the current scan; skipping Lynis remediation.' ;;
            *) warn "Lynis scan failed (status $scan_status); skipping Lynis remediation." ;;
        esac
        return 1
    fi

    while IFS= read -r line; do
        [[ -n $line ]] && plan+=("$line")
    done < <(lynis_plan_fixes "$report")

    if (( ${#plan[@]} == 0 )); then
        info 'No mapped Lynis findings require changes. Unmapped findings remain advisory.'
        return 0
    fi

    header 'Planned Lynis remediations' >&3
    for line in "${plan[@]}"; do
        IFS=$'\t' read -r test_id path current proposed impact <<< "$line"
        printf 'Test %s\n' "$test_id" >&3
        printf '  Path: %s\n' "$path" >&3
        printf '  Current: %s\n' "$current" >&3
        printf '  Proposed: %s\n' "$proposed" >&3
        printf '  Impact: %s\n' "$impact" >&3
    done
    printf 'Only explicitly mapped Testpress-managed fixes are applied. Unmapped findings remain advisory.\n' >&3
    printf 'Apply these Lynis remediations? [y/N] ' >&3
    IFS= read -r answer <&3 || return 1
    [[ ${answer,,} == y || ${answer,,} == yes ]] || { warn 'Lynis remediations declined.'; return 1; }

    before=$(mktemp)
    after=$(mktemp)
    cp -- "$report" "$before" || { rm -f -- "$before" "$after"; return 1; }

    for line in "${plan[@]}"; do
        IFS=$'\t' read -r test_id path current proposed impact <<< "$line"
        # Recheck host state in case files changed during confirmation.
        local still_needed=0 line2
        while IFS= read -r line2; do
            [[ $line2 == "$test_id"$'\t'"$path"$'\t'* ]] && still_needed=1
        done < <(lynis_plan_fixes "$before")
        if (( ! still_needed )); then
            warn "Stopping: $test_id for $path host state changed or is already compliant."
            rm -f -- "$before" "$after"
            return 1
        fi
        if lynis_apply_fix "$test_id" "$path"; then
            success "Applied $test_id for $path."
        else
            warn "Failed to apply $test_id for $path."
            rm -f -- "$before" "$after"
            return 1
        fi
    done

    info 'Running Lynis audit after remediation…'
    if ! lynis_scan "$report" scan_status; then
        warn "Post-remediation Lynis scan failed (status $scan_status); cannot confirm cleared findings."
        rm -f -- "$before" "$after"
        return 1
    fi
    cp -- "$report" "$after" || { rm -f -- "$before" "$after"; return 1; }

    local remaining=0
    for line in "${plan[@]}"; do
        IFS=$'\t' read -r test_id path current proposed impact <<< "$line"
        if lynis_report_has_test "$before" "$test_id" && ! lynis_report_has_test "$after" "$test_id"; then
            success "Lynis $test_id cleared after remediation."
        elif lynis_report_has_test "$after" "$test_id"; then
            warn "Lynis $test_id still reported."
            remaining=1
        fi
    done
    rm -f -- "$before" "$after"
    (( remaining == 0 ))
}

lynis_scan() {
    local report=$1
    local -n scan_status_ref=$2
    local started output mtime
    started=$(date +%s) || return 1
    if ! command -v lynis >/dev/null; then
        scan_status_ref=missing
        return 1
    fi
    mkdir -p -- "$(dirname -- "$report")" || return 1
    if output=$(lynis audit system --quick --report-file "$report" 2>&1); then
        scan_status_ref=$?
    else
        scan_status_ref=$?
        printf '%s\n' "$output" >&2
    fi
    [[ -f $report ]] || { scan_status_ref=report-missing; return 1; }
    mtime=$(stat -c %Y -- "$report" 2>/dev/null) || { scan_status_ref=report-missing; return 1; }
    (( mtime >= started )) || { scan_status_ref=stale-report; return 1; }
    case $scan_status_ref in
        0|78) return 0 ;;
        *) return 1 ;;
    esac
}

lynis_report_has_test() {
    local report=$1 test_id=$2
    grep -Eq "^(suggestion|warning)\[\]=${test_id}([|:]|$)" "$report"
}

lynis_managed_file_fix() {
    # stdout: path\tcurrent\tproposed\timpact
    local path=$1 expected_mode=$2 expected_owner=$3 expected_group=$4 impact=$5
    [[ -e $path || -L $path ]] || return 1
    local current owner group mode
    owner=$(stat -c %U -- "$path" 2>/dev/null) || return 1
    group=$(stat -c %G -- "$path" 2>/dev/null) || return 1
    mode=$(stat -c %a -- "$path" 2>/dev/null) || return 1
    current="owner=${owner} group=${group} mode=${mode}"
    [[ $owner == "$expected_owner" && $group == "$expected_group" && $mode == "$expected_mode" ]] && return 1
    printf '%s\t%s\t%s\t%s\n' "$path" "$current" "owner=${expected_owner} group=${expected_group} mode=${expected_mode}" "$impact"
}

lynis_plan_fixes() {
    # stdout: test_id\tpath\tcurrent\tproposed\timpact
    # Only fix files managed by server-bootstrap (FILE-7524 in Lynis 3.x tests_file_permissions).
    local report=$1
    local fix dropin
    if lynis_report_has_test "$report" FILE-7524; then
        # lock_bootstrap creates $state_dir 0700 root-owned.
        if fix=$(lynis_managed_file_fix "$state_dir" 700 root root "Restricts server-bootstrap state/backups; no service restart."); then
            printf 'FILE-7524\t%s\n' "$fix"
        fi
        # NetBird DNS preservation drop-in contains only DNS IPs.
        dropin=$(netbird_resolved_dropin)
        if fix=$(lynis_managed_file_fix "$dropin" 644 root root "No service restart; only permissions/ownership change."); then
            printf 'FILE-7524\t%s\n' "$fix"
        fi
    fi
}

lynis_apply_fix() {
    local test_id=$1 path=$2 dropin
    dropin=$(netbird_resolved_dropin)
    case "$test_id:$path" in
        FILE-7524:"$state_dir")
            chown root:root -- "$path" && chmod 700 -- "$path"
            ;;
        FILE-7524:"$dropin")
            chown root:root -- "$path" && chmod 644 -- "$path"
            ;;
        *)
            return 1
            ;;
    esac
}
