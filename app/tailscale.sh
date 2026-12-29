#!/bin/sh
# tailscale.sh start | stop | status. The way to the PC: a proxy on 127.0.0.1:1056.
# The state must keep file permissions, which /mnt/us cannot, so it works in /tmp and is copied back.
cd "$(dirname "$0")/tailscale" 2>/dev/null || exit 1
state=/tmp/tailscale
case $1 in
status) pidof tailscaled >/dev/null ;;
start)
    pidof tailscaled >/dev/null && exit 0
    mkdir -p "$state"
    chmod 700 "$state"
    [ -e "$state/tailscaled.state" ] || cp tailscaled.state "$state/" || exit 1
    ifconfig lo 127.0.0.1 up
    SSL_CERT_FILE="$PWD/ca-bundle.crt" ./tailscaled --statedir="$state/" --tun=userspace-networking \
        --outbound-http-proxy-listen=127.0.0.1:1056 >"$state/log" 2>&1 &
    sleep 3
    ./tailscale up --accept-routes --accept-dns=false --netfilter-mode=off --timeout=60s ;;
stop)
    pidof tailscaled >/dev/null || exit 0
    killall tailscaled
    for _ in 1 2 3 4 5 6 7 8 9 10; do pidof tailscaled >/dev/null || break; sleep 1; done
    # Written next to the old copy first, so a power cut never leaves half a file.
    [ ! -s "$state/tailscaled.state" ] || { cp "$state/tailscaled.state" tailscaled.state.new && mv tailscaled.state.new tailscaled.state; } ;;
esac
