#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
out="$root/app/ios/Native"
mkdir -p "$out"
cd "$root/daemon"
sdk=$(xcrun --sdk iphoneos --show-sdk-path)
export CC
CC=$(xcrun --sdk iphoneos --find clang)
export CGO_CFLAGS="-isysroot $sdk -arch arm64 -miphoneos-version-min=15.0"
export CGO_LDFLAGS="$CGO_CFLAGS"
GOOS=ios GOARCH=arm64 CGO_ENABLED=1 go build -trimpath -buildmode=c-archive \
    -o "$out/libcoursive_daemon.a" ./cmd/coursive-daemon-ios
test -s "$out/libcoursive_daemon.h"
