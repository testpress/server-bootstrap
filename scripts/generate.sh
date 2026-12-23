#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."

generate() {
    local name=$1 libs=$2
    docker run --rm --user "$(id -u):$(id -g)" --volume "$PWD:/app" \
        -e "BASHLY_SOURCE_DIR=src/$name" \
        -e "BASHLY_EXTRA_LIB_DIRS=$libs" \
        dannyben/bashly generate --env production
}

# Only bundle the libraries each script actually uses (Bashly searches extra_lib_dirs recursively).
generate bootstrap      "src/lib/core,src/lib/docker,src/lib/netbird,src/lib/node-exporter,src/lib/ufw,src/lib/ssh-policy,src/lib/warpgate,src/lib/security-audit"
generate warpgate       "src/lib/core,src/lib/ufw,src/lib/ssh-policy,src/lib/warpgate"
generate netbird        "src/lib/core,src/lib/netbird"
generate docker         "src/lib/core,src/lib/docker"
generate node-exporter  "src/lib/core,src/lib/docker,src/lib/ufw,src/lib/node-exporter"
generate security-audit "src/lib/core,src/lib/ufw,src/lib/ssh-policy,src/lib/netbird,src/lib/node-exporter,src/lib/security-audit"
