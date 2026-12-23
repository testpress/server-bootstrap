#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."
source src/lib/netbird/netbird.sh

ss() {
    printf '%s\n' "$socket_rows"
}

socket_rows='UNCONN 0 0 127.0.0.53:53 0.0.0.0:*'
netbird_stub_listening

socket_rows='UNCONN 0 0 127.0.0.53%lo:53 0.0.0.0:*'
netbird_stub_listening

socket_rows=$'UNCONN 0 0 127.0.0.54:53 0.0.0.0:*\nUNCONN 0 0 0.0.0.0:53 127.0.0.53:53'
if netbird_stub_listening; then
    printf '%s\n' 'Accepted a different DNS listener or a peer address.' >&2
    exit 1
fi

# A quiet match must consume the whole stream so a busy ss producer can finish.
ss() {
    printf '%s\n' 'UNCONN 0 0 127.0.0.53%lo:53 0.0.0.0:*'
    printf 'UNCONN 0 0 127.0.0.54:53 0.0.0.0:* %s\n' {1..20000}
}
netbird_stub_listening

ss() {
    printf '%s\n' 'UNCONN 0 0 127.0.0.53%lo:53 0.0.0.0:*'
    return 1
}
if netbird_stub_listening; then
    printf '%s\n' 'Accepted output from a failed ss command.' >&2
    exit 1
fi

printf '%s\n' 'NetBird DNS stub validation passed.'
