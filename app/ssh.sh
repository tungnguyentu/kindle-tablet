#!/bin/sh
# ssh.sh start | stop | status. Port 2222, only for the keys in ssh/settings/SSH/authorized_keys.
cd "$(dirname "$0")/ssh" 2>/dev/null || exit 1
pid=/tmp/dropbear_tablet.pid
running() { [ -e "$pid" ] && kill -0 "$(cat "$pid")" 2>/dev/null; }
firewall() {
    iptables "$1" INPUT -p tcp --dport 2222 -m conntrack --ctstate NEW,ESTABLISHED -j ACCEPT
    iptables "$1" OUTPUT -p tcp --sport 2222 -m conntrack --ctstate ESTABLISHED -j ACCEPT
}
case $1 in
status) running ;;
start) running || { firewall -A; ./dropbear -E -R -p2222 -P "$pid" -s; } ;;
stop) ! running || { kill "$(cat "$pid")"; rm -f "$pid"; firewall -D; } ;;
esac
