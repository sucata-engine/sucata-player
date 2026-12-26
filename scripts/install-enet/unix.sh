#!/usr/bin/env bash

set -e

ENET_TAG=v1.3.18

ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
WORK_DIR="$ROOT_DIR/temp/enet-build"

case "$(uname -s)" in
  Darwin) LIB_OS=darwin ;;
  Linux) LIB_OS=linux ;;
  *) echo "Unsupported OS for building ENet: $(uname -s)" >&2; exit 1 ;;
esac

rm -rf "$WORK_DIR"
mkdir -p "$WORK_DIR"
git clone --depth 1 --branch "$ENET_TAG" https://github.com/lsalzman/enet.git "$WORK_DIR/src"

CFLAGS="-O2 -fPIC -I$WORK_DIR/src/include -DHAS_SOCKLEN_T=1 -DHAS_POLL=1 -DHAS_FCNTL=1 -DHAS_MSGHDR_FLAGS=1 -DHAS_GETADDRINFO=1 -DHAS_GETNAMEINFO=1 -DHAS_INET_PTON=1 -DHAS_INET_NTOP=1"
if [ "$LIB_OS" = "darwin" ]; then
  CFLAGS="$CFLAGS -arch $(uname -m) -mmacosx-version-min=11.0"
fi

for f in callbacks compress host list packet peer protocol unix; do
  cc $CFLAGS -c "$WORK_DIR/src/$f.c" -o "$WORK_DIR/$f.o"
done

mkdir -p "$ROOT_DIR/src/enet/lib/$LIB_OS"
rm -f "$ROOT_DIR/src/enet/lib/$LIB_OS/libenet.a"
ar rcs "$ROOT_DIR/src/enet/lib/$LIB_OS/libenet.a" "$WORK_DIR"/*.o
rm -rf "$WORK_DIR"

echo "ENet installed at src/enet/lib/$LIB_OS/libenet.a"
