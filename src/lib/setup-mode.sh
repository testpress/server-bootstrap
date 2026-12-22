setup_mode() {
    local flag selected=
    for flag in --setup --status --finalize-ssh; do
        if [[ -n ${args[$flag]:-} ]]; then
            [[ -z $selected ]] || fail 'Choose only one of --setup, --status, or --finalize-ssh.'
            selected=$flag
        fi
    done

    if [[ -n ${args[ssh_connection]+x} && -z $selected ]]; then
        fail 'Specify --setup or --finalize-ssh when passing SSH connection details.'
    fi
    printf '%s\n' "${selected:---setup}"
}
