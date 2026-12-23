colors_enabled() {
    # Test the destination after redirection, including prompts written with >&3.
    [[ -t 1 && -n ${TERM:-} && $TERM != dumb && -z ${NO_COLOR:-} ]]
}

paint() {
    if colors_enabled; then
        printf '\033[%sm%s\033[0m' "$1" "$2"
    else
        printf '%s' "$2"
    fi
}

inline_bold() { paint 1 "$1"; }
