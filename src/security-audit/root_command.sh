local format=text
[[ -z ${args[--prometheus]:-} ]] || format=prometheus
security_audit "$format" "${args[--ssh-port]}"
