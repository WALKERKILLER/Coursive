#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
platform=${1:-iphoneos}
case "$platform" in
    iphoneos) arch=arm64; target=arm64-apple-ios17.0 ;;
    iphonesimulator) arch=$(uname -m); target="$arch-apple-ios17.0-simulator" ;;
    *) echo "Expected iphoneos or iphonesimulator" >&2; exit 2 ;;
esac
out="$root/app/ios/Native/$platform"
mkdir -p "$out"
cd "$root/daemon"
sdk=$(xcrun --sdk "$platform" --show-sdk-path)
export CC
CC=$(xcrun --sdk "$platform" --find clang)
export CGO_CFLAGS="-isysroot $sdk -target $target"
export CGO_LDFLAGS="$CGO_CFLAGS"
GOOS=ios GOARCH=${arch/x86_64/amd64} CGO_ENABLED=1 go build -trimpath -buildmode=c-archive \
    -o "$out/libcoursive_daemon.a" ./cmd/coursive-daemon-ios
test -s "$out/libcoursive_daemon.h"
