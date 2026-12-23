setup_mode() {
    local flag selected=
    for flag in --setup --audit --harden --status --finalize-ssh; do
        if [[ -n ${args[$flag]:-} ]]; then
            [[ -z $selected ]] || fail 'Choose only one operation.'
            selected=$flag
        fi
    done

    if [[ -n ${args[ssh_connection]+x} && $selected != --setup && $selected != --finalize-ssh ]]; then
        fail 'Specify --setup or --finalize-ssh when passing SSH connection details.'
    fi
    printf '%s\n' "${selected:---setup}"
}
