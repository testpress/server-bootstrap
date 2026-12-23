fail() {
    { paint '1;31' 'Error:'; printf ' %s\n' "$*"; } >&2
    exit 1
}

info() { paint 2 "$1"; printf '\n'; }
success() { paint '1;32' '✔'; printf ' %s\n' "$1"; }
warn() { paint '1;33' "$1"; printf '\n'; }

header() {
    printf '\n'
    local title="━━━ $1 ━━━"
    if colors_enabled; then
        # Bashly's color helpers interpret backslash escapes.
        cyan_bold "${title//\\/\\\\}"
    else
        printf '%s\n' "$title"
    fi
    printf '\n'
}

kv_line() {
    local label
    printf -v label '%-17s' "$1:"
    printf '   '
    paint 2 "$label"
    inline_bold "$2"
    printf '\n'
}
