docker_on_host() {
    env -u DOCKER_CONTEXT -u DOCKER_HOST -u DOCKER_TLS_VERIFY -u DOCKER_CERT_PATH \
        docker --host unix:///var/run/docker.sock "$@"
}

docker_setup() (
    header 'Docker setup'
    if ! command -v docker >/dev/null; then
        info 'Installing Docker Engine from the Ubuntu package repository…'
        apt-get update &&
            DEBIAN_FRONTEND=noninteractive apt-get install -y --no-remove --no-install-recommends docker.io ||
            fail 'Could not install Docker from the Ubuntu package repository.'
        info 'Enabling and starting Docker…'
        systemctl enable --now docker.service || fail 'Could not enable and start Docker.'
    else
        info 'Docker is already installed.'
    fi
    info 'Checking the local Docker daemon…'
    docker_on_host info >/dev/null || fail 'Docker is installed, but its local daemon is unavailable.'
    success 'Docker is ready.'
)
