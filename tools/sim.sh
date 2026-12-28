#!/bin/bash
# Runs the real KOReader (desktop build) at the size of the Kindle on a hidden display, with this plugin.
# Usage: tools/sim.sh start | stop | shot OUT.png | tap X Y | hold X Y | type TEXT | log
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
sim=${KINDLE_SIM:-$HOME/.cache/kindle-tablet-sim}
export DISPLAY=:97
case ${1:-} in
start)
    "$0" stop
    mkdir -p "$sim/home/plugins"
    ln -sfn "$root/kindletablet.koplugin" "$sim/home/plugins/kindletablet.koplugin"
    # Without this file KOReader opens its first-run help instead of the file list.
    [ -e "$sim/home/settings.reader.lua" ] || echo 'return { ["quickstart_shown_version"] = 99999999999, ["color_rendering"] = false, ["lastdir"] = "'"$sim"'/home" }' > "$sim/home/settings.reader.lua"
    Xvfb $DISPLAY -screen 0 600x800x24 -nolisten tcp >/dev/null 2>&1 & echo $! > "$sim/xvfb.pid"
    sleep 1
    cd "$sim/lib/koreader"
    # HOME points into the simulator, or the book list would show and open the real files of the user.
    env -u WAYLAND_DISPLAY HOME="$sim/home" SDL_VIDEODRIVER=x11 KO_HOME="$sim/home" KO_MULTIUSER=1 LC_ALL=en_US.UTF-8 \
        EMULATE_READER_W=600 EMULATE_READER_H=800 ./luajit reader.lua -d "$sim/home" > "$sim/log.txt" 2>&1 & echo $! > "$sim/koreader.pid"
    sleep 4 ;;
stop)
    for name in koreader xvfb; do
        [ -e "$sim/$name.pid" ] && kill "$(cat "$sim/$name.pid")" 2>/dev/null || true
        rm -f "$sim/$name.pid"
    done
    sleep 0.5 ;;
shot) magick import -window root "$2" ;;
tap) xdotool mousemove "$2" "$3" mousedown 1; sleep 0.08; xdotool mouseup 1; sleep 0.7 ;;
hold) xdotool mousemove "$2" "$3" mousedown 1; sleep 0.9; xdotool mouseup 1; sleep 0.7 ;;
type) xdotool type --delay 60 "$2"; sleep 0.5 ;;
log) cat "$sim/log.txt" ;;
*) sed -n 2,3p "$0"; exit 2 ;;
esac
