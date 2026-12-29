#!/bin/sh
# Installs the standalone app: deploy.sh KINDLE_IP. An SSH server must run on the Kindle, from KOReader or from the app.
# KOReader is not changed. The first install copies the saved data, Tailscale and SSH from it.
set -eu
cd "$(dirname "$(readlink -f "$0")")"
ip=$1
config=~/.config/kindle-tablet/config.lua
[ -e "$config" ] || { echo "Missing $config"; exit 1; }
[ build/kt -nt src/kt.c ] || ./build.sh kindle
(cd lua && for t in test_*.lua; do luajit "$t"; done)
new=$(mktemp -d)
trap 'rm -rf "$new"' EXIT
mkdir "$new/lua" "$new/screens"
cp build/kt start.sh tailscale.sh ssh.sh "$new/"
cp "Kindle Tablet.sh" "$new/launcher.sh"
cp -r fonts "$new/"
cp lua/*.lua "$new/lua/"
cp -r ../kindletablet.koplugin/*.lua ../kindletablet.koplugin/icons ../kindletablet.koplugin/fonts "$new/screens/"
rm "$new"/lua/test_* "$new"/screens/test_*
cp "$config" "$new/screens/config.lua"
(cd "$new" && find . -type f ! -name SHA256SUMS -exec sha256sum {} + >SHA256SUMS)
[ "$ip" != --pack ] || { mkdir -p "$2"; cp -r "$new/." "$2"; exit 0; }
tar -czf - -C "$new" . | ssh -i ~/.ssh/kindle_deck_ed25519 -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=10 -p 2222 "root@$ip" 'set -e
    app=/mnt/us/kindletablet; ko=/mnt/us/koreader; new=$app/new
    mkdir -p $app/data; rm -rf $new; mkdir $new; cd $new; tar -xzf -
    sha256sum -c SHA256SUMS >/dev/null; rm SHA256SUMS
    # Notes and tasks are one file, saved posts and the conversation are a folder. Each can be missing.
    for part in kindle_tablet.lua kindle_tablet_data; do
        [ -e $app/data/$part ] || [ ! -e $ko/settings/$part ] || cp -r $ko/settings/$part $app/data/
    done
    # 16 MB, so it comes from KOReader on the Kindle and not over the network.
    [ -e $app/cjk.otf ] || { cp $ko/fonts/noto/NotoSansCJKsc-Regular.otf $app/cjk.new && mv $app/cjk.new $app/cjk.otf; }
    if [ ! -e $app/tailscale/tailscaled.state ]; then
        ts=$ko/plugins/tailscale.koplugin/bin; mkdir -p $app/tailscale
        cp $ts/tailscale $ts/tailscaled $ko/data/ca-bundle.crt $app/tailscale/
        state=/tmp/tailscale/tailscaled.state; [ -s $state ] || state=$ts/tailscaled.state
        cp $state $app/tailscale/
    fi
    if [ ! -e $app/ssh/dropbear ]; then
        mkdir -p $app/ssh/libs $app/ssh/settings
        cp $ko/libs/libz.so.1 $app/ssh/libs/ 2>/dev/null || true
        cp -r $ko/settings/SSH $app/ssh/settings/; cp $ko/dropbear $app/ssh/
    fi
    cd $app
    for part in kt start.sh tailscale.sh ssh.sh lua screens fonts; do
        rm -rf $part.old; [ ! -e $part ] || mv $part $part.old; mv new/$part $part; rm -rf $part.old
    done
    mv new/launcher.sh "/mnt/us/documents/Kindle Tablet.sh"; rmdir new; sync; ls; df -h /mnt/us | tail -1'
echo "OK. Open Kindle Tablet in the Kindle library."
