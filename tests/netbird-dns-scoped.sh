#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."
source src/lib/netbird/netbird.sh

domain_output='wt0: netbird.selfhosted'
default_route_output='Link 2 (wt0): no'
dns_output='Link 2 (wt0): 100.88.255.254'
address_output=$'2: wt0    inet 100.88.1.2/16 brd 100.88.255.255 scope global wt0\n2: wt0    inet6 fd01:8837:b1bf:8ddc::1/64 scope global'

resolvectl() {
    case $1 in
        domain) printf '%s\n' "$domain_output" ;;
        default-route) printf '%s\n' "$default_route_output" ;;
        dns) printf '%s\n' "$dns_output" ;;
        *) return 1 ;;
    esac
}

ip() {
    printf '%s\n' "$address_output"
}

expect_scoped() {
    local label=$1
    if ! netbird_dns_is_scoped wt0; then
        printf 'Expected scoped DNS: %s\n' "$label" >&2
        exit 1
    fi
}

expect_rejected() {
    local label=$1 expected=$2 status
    if netbird_dns_is_scoped wt0; then
        status=0
    else
        status=$?
    fi
    if (( status != expected )); then
        printf 'Expected exit %d for %s, got %d\n' "$expected" "$label" "$status" >&2
        exit 1
    fi
}

# NetBird DNS without reverse DNS zones.
expect_scoped 'netbird.selfhosted only'
domain_output='wt0: ~netbird.selfhosted'
expect_scoped 'routing-only netbird.selfhosted'

# IPv4 reverse DNS zone corresponding to 100.88.0.0/16.
domain_output='wt0: ~netbird.selfhosted ~88.100.in-addr.arpa'
expect_scoped 'IPv4 reverse zone'

# IPv6 reverse DNS zone corresponding to fd01:8837:b1bf:8ddc::/64.
domain_output='wt0: ~netbird.selfhosted ~c.d.d.8.f.b.1.b.7.3.8.8.1.0.d.f.ip6.arpa'
expect_scoped 'IPv6 reverse zone'

# Both reverse zones as configured by NetBird v0.85.2.
domain_output='wt0: netbird.selfhosted ~88.100.in-addr.arpa ~c.d.d.8.f.b.1.b.7.3.8.8.1.0.d.f.ip6.arpa'
expect_scoped 'IPv4 and IPv6 reverse zones'

# Reverse zones come from the current overlay prefixes, not fixed addresses.
address_output=$'2: wt0    inet 100.64.1.2/16 brd 100.64.255.255 scope global wt0\n2: wt0    inet6 fd00:1234:5678:9abc::1/64 scope global'
domain_output='wt0: ~netbird.selfhosted ~64.100.in-addr.arpa ~c.b.a.9.8.7.6.5.4.3.2.1.0.0.d.f.ip6.arpa'
expect_scoped 'different overlay IPv4 and IPv6 reverse zones'
domain_output='wt0: ~netbird.selfhosted ~88.100.in-addr.arpa'
expect_rejected 'stale IPv4 reverse zone' 2
domain_output='wt0: ~netbird.selfhosted ~c.d.d.8.f.b.1.b.7.3.8.8.1.0.d.f.ip6.arpa'
expect_rejected 'stale IPv6 reverse zone' 2
address_output=$'2: wt0    inet 100.88.1.2/16 brd 100.88.255.255 scope global wt0\n2: wt0    inet6 fd01:8837:b1bf:8ddc::1/64 scope global'

# Unrelated forward, reverse, and catch-all domains are unsafe.
domain_output='wt0: netbird.selfhosted example.com'
expect_rejected 'unrelated forward domain' 2
domain_output='wt0: ~netbird.selfhosted ~example.com'
expect_rejected 'unrelated routing-only forward domain' 2
domain_output='wt0: ~netbird.selfhosted ~1.168.192.in-addr.arpa'
expect_rejected 'unrelated IPv4 reverse zone' 2
domain_output='wt0: ~netbird.selfhosted ~0.100.in-addr.arpa'
expect_rejected 'broader IPv4 reverse zone' 2
domain_output='wt0: ~netbird.selfhosted ~1.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.ip6.arpa'
expect_rejected 'unrelated IPv6 reverse zone' 2
domain_output='wt0: ~netbird.selfhosted ~.'
expect_rejected 'catch-all routing domain' 2

# Default DNS routing and missing server / domains remain invalid.
domain_output='wt0: netbird.selfhosted ~88.100.in-addr.arpa'
default_route_output='Link 2 (wt0): yes'
expect_rejected 'default DNS route' 2
default_route_output='Link 2 (wt0): no'
dns_output='Link 2 (wt0): '
expect_rejected 'missing NetBird DNS server' 1
dns_output='Link 2 (wt0): 100.88.255.254'
domain_output='wt0: '
expect_rejected 'missing DNS domains' 1

printf '%s\n' 'NetBird split DNS validation passed.'
