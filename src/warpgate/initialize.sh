warpgate() {
    local mode=$1 connection=$2
    local -a setup_connection
    if (( EUID != 0 )); then
        case $mode in
            --setup)
                run_with_sudo warpgate "$mode" "$connection"
                return
                ;;
            --finalize-ssh)
                warn_finalize
                run_with_sudo warpgate "$mode" "$SSH_CONNECTION"
                return
                ;;
        esac
    fi
    require_root
    lock_bootstrap

    case $mode in
        --status) show_progress ;;
        --finalize-ssh)
            open_terminal
            finalize_ssh "$connection"
            ;;
        --setup)
            [[ ! -f $state_dir/completed ]] || fail 'SSH setup has already been finalized.'
            open_terminal
            if [[ ! -f $state_dir/pending ]]; then
                local groups
                groups=$(id -nG ubuntu 2>/dev/null) && [[ " $groups " == *' sudo '* ]] ||
                    fail 'The ubuntu account must already have sudo access.'
                read_setup_connection "$connection" setup_connection
                stage_ssh "${setup_connection[@]}"
            fi
            print_warpgate_setup
            ;;
    esac
}
