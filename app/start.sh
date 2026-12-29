#!/bin/sh
# Starts Kindle Tablet on the Kindle and gives the screen back to Amazon at the end, also after a crash.
cd "$(dirname "$0")" || exit 1
if pidof reader.lua kt >/dev/null 2>&1; then echo "KOReader or Kindle Tablet is open already." >&2; exit 1; fi
[ ! -e app.log ] || { tail -c 200000 app.log >app.log.new; mv -f app.log.new app.log; }
exec >>app.log 2>&1
echo "== start $(date)"
# The static C library reads no Kindle time zone, so it gets the offset, with the sign that POSIX wants.
z=$(date +%z)
case $z in +*) sign=- ;; *) sign=+ ;; esac
hours=${z#?}
export TZ="LOC$sign${hours%??}:${hours#??}"

give_back() {
    trap '' TERM INT HUP
    lipc-set-prop -i com.lab126.powerd preventScreenSaver 0
    sh ./tailscale.sh stop
    sh ./ssh.sh stop
    killall -CONT awesome
    lipc-set-prop com.lab126.pillow disableEnablePillow enable
    lipc-set-prop com.lab126.appmgrd start app://com.lab126.booklet.home
    echo "== end $(date)"
}
trap 'kill "$app" 2>/dev/null' TERM INT HUP
lipc-set-prop com.lab126.pillow disableEnablePillow disable
killall -STOP awesome
sh ./tailscale.sh start &
[ ! -e ssh-on-start ] || sh ./ssh.sh start
./kt lua/main.lua &
app=$!
wait "$app"
echo "app ended with code $?"
give_back
