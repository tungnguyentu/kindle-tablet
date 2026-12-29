#!/bin/sh
# Builds the standalone program: ./build.sh sim (this PC) or ./build.sh kindle (one static ARM file, needs Docker).
set -eu
cd "$(dirname "$0")"
mkdir -p build
flags="-O2 -Wall -Wextra -Wno-unused-function -Wno-misleading-indentation -Wno-sign-compare"
case ${1:-sim} in
sim) cc $flags -o build/kt-sim src/kt.c $(pkg-config --cflags --libs luajit) -lm ;;
kindle)
    docker run --rm --platform linux/arm/v7 -v "$PWD:/app" -w /app alpine:3.22 sh -c "
        apk add -q --no-cache gcc musl-dev linux-headers luajit-dev
        gcc $flags -static -s -I/usr/include/luajit-2.1 -o build/kt src/kt.c /usr/lib/libluajit-5.1.a -lm
        chown $(id -u):$(id -g) build/kt" ;;
esac
