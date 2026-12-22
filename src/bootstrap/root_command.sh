local mode
mode=$(setup_mode)
bootstrap "$mode" "${args[ssh_connection]-${SSH_CONNECTION:-}}"
