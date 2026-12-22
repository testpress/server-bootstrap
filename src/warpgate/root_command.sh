local mode
mode=$(setup_mode)
warpgate "$mode" "${args[ssh_connection]-${SSH_CONNECTION:-}}"
