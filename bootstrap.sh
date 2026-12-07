#!/usr/bin/env bash
set +x
set -euo pipefail

fail() {
    printf 'Error: %s\n' "$*" >&2
    exit 1
}

setup_hostname() {
    local current requested

    current=$(hostnamectl --static)
    printf 'Hostname [%s]: ' "$current" >&3
    IFS= read -r requested <&3 || fail 'Could not read hostname.'
    requested=${requested:-$current}

    if [[ $requested == "$current" ]]; then
        printf 'Hostname is already %s. Skipping.\n' "$current"
        return
    fi

    if [[ ! $requested =~ ^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$ ]]; then
        fail 'Use a hostname of 1–63 lowercase letters, digits, or hyphens, starting and ending with a letter or digit.'
    fi

    hostnamectl set-hostname "$requested"
    printf 'Hostname set to %s.\n' "$requested"
}

setup_ubuntu_user() {
    local password confirmation

    printf '%s\n' \
        'Get the project password from https://vault.testpress.in.' \
        'For a new project, create a vault entry, generate and save a password, then paste it here.' >&3
    if getent passwd ubuntu >/dev/null; then
        printf 'The ubuntu account already exists. This will set its password and ensure sudo access.\n' >&3
    fi

    printf 'Password for ubuntu (hidden): ' >&3
    IFS= read -rs password <&3 || fail 'Could not read password.'
    printf '\nConfirm password (hidden): ' >&3
    IFS= read -rs confirmation <&3 || fail 'Could not read password confirmation.'
    printf '\n' >&3

    [[ -n $password ]] || fail 'Password cannot be empty.'
    [[ $password == "$confirmation" ]] || fail 'Passwords do not match.'

    if ! getent passwd ubuntu >/dev/null; then
        useradd --create-home --shell /bin/bash ubuntu
    fi
    printf 'ubuntu:%s\n' "$password" | chpasswd
    unset password confirmation
    usermod --append --groups sudo ubuntu
    printf 'The ubuntu account is configured with sudo access.\n'
}

main() {
    (( EUID == 0 )) || fail 'Run this script with sudo or as root.'
    # shellcheck source=/dev/null
    . /etc/os-release
    [[ ${ID:-} == ubuntu ]] || fail 'This script requires Ubuntu.'
    getent group sudo >/dev/null || fail 'The sudo group is missing.'
    { exec 3<>/dev/tty; } 2>/dev/null || fail 'Run this script from an interactive terminal.'

    setup_hostname
    setup_ubuntu_user
}

main "$@"
