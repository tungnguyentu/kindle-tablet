#!/bin/sh
# Copy the plugin to the Kindle over Wi-Fi. KOReader's SSH server must be running.
# Usage: deploy.sh [kindle-ip]    The default address is read from ~/.config/kindle-deck/kindle-ip.
set -eu
cd "$(dirname "$(readlink -f "$0")")/kindletablet.koplugin"
config=~/.config/kindle-tablet/config.lua
ip=${1:-$(cat ~/.config/kindle-deck/kindle-ip)}
plugins=/mnt/us/koreader/plugins
for f in *.lua; do luajit -bl "$f" >/dev/null; done
for t in test_*.lua; do luajit "$t"; done
[ -e "$config" ] || { echo "Missing $config"; exit 1; }
files="$(ls *.lua | grep -vE "^(test_.*|config).lua$") icons fonts"
# The checksums travel inside the archive: the Kindle's SSH server refuses a very long command.
sums=$(mktemp -d)
cp "$config" "$sums/config.lua"
trap 'rm -rf "$sums"' EXIT
find $files -type f -exec sha256sum {} + > "$sums/SHA256SUMS"
# The new copy is unpacked next to the live plugin and swapped in only when every checksum matches.
# config.lua comes from ~/.config/kindle-tablet. The previous version is kept in /mnt/us/kindletablet-previous.
tar -cf - $files -C "$sums" SHA256SUMS config.lua | ssh -i ~/.ssh/kindle_deck_ed25519 -o IdentitiesOnly=yes -o BatchMode=yes \
    -o ConnectTimeout=10 -p 2222 "root@$ip" "set -e
        new=/mnt/us/kindletablet-new; old=/mnt/us/kindletablet-previous; live=$plugins/kindletablet.koplugin
        rm -rf \$new; mkdir \$new; cd \$new; tar -xf -
        sha256sum -c SHA256SUMS >/dev/null; rm SHA256SUMS
        cd /; rm -rf \$old; [ ! -e \$live ] || mv \$live \$old; mv \$new \$live; sync; ls \$live"
echo "OK. Restart KOReader to load it."
