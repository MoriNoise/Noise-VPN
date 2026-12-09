#!/bin/bash
# The macOS VPN runtime (like windows/xray): Xray + sing-box for arm64 and
# x86_64, kept in the repo as separate files (a universal sing-box is over
# GitHub's 100 MB file limit). bundle_runtime.sh merges them with lipo.
#
# This script (re)downloads them, pinned by SHA-256. It does nothing when the
# files are already there, unless run with --force.
#
#   Xray-core v26.11.9  https://github.com/XTLS/Xray-core       (MPL-2.0)
#   sing-box  v1.14.4   https://github.com/SagerNet/sing-box    (GPL-3.0)
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FILES=(xray-arm64 xray-x86_64 sing-box-arm64 sing-box-x86_64 geoip.dat geosite.dat)

if [ "${1:-}" != "--force" ]; then
  complete=1
  for f in "${FILES[@]}"; do [ -f "$HERE/$f" ] || complete=0; done
  if [ "$complete" = 1 ]; then
    echo "macOS VPN runtime already in $HERE"
    exit 0
  fi
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

XRAY_VERSION=v26.11.9
XRAY_ARM64_SHA=233f0c66681cd0726f81a6b2b6ed6a5710869e312047b522e46ed53035bebd26
XRAY_X64_SHA=488963e676e06f5e48547f9dd38116aaca8de4234959b4272ae8f284e658dfd0
SINGBOX_VERSION=1.14.4
SINGBOX_ARM64_SHA=0d8c7f5ed5d587b0f1a5e9772a708ec3bfa4ac4c9329604b01d8d9c2ba406838
SINGBOX_X64_SHA=eae86b9b033bba50b7c44ab719e4bfac0aca05efd28483390ed3aa510f32db25

get() { # url out sha
  curl -fsSL --retry 3 -o "$2" "$1"
  local got
  got=$(shasum -a 256 "$2" | awk '{print $1}')
  if [ "$got" != "$3" ]; then
    echo "error: SHA-256 mismatch for $1 ($got)" >&2
    exit 1
  fi
}

XR="https://github.com/XTLS/Xray-core/releases/download/$XRAY_VERSION"
get "$XR/Xray-macos-arm64-v8a.zip" "$TMP/xray-arm64.zip" "$XRAY_ARM64_SHA"
get "$XR/Xray-macos-64.zip" "$TMP/xray-x64.zip" "$XRAY_X64_SHA"
mkdir -p "$TMP/xa" "$TMP/xx"
unzip -q -o "$TMP/xray-arm64.zip" -d "$TMP/xa"
unzip -q -o "$TMP/xray-x64.zip" -d "$TMP/xx"

SB="https://github.com/SagerNet/sing-box/releases/download/v$SINGBOX_VERSION"
get "$SB/sing-box-$SINGBOX_VERSION-darwin-arm64.tar.gz" "$TMP/sb-arm64.tgz" "$SINGBOX_ARM64_SHA"
get "$SB/sing-box-$SINGBOX_VERSION-darwin-amd64.tar.gz" "$TMP/sb-x64.tgz" "$SINGBOX_X64_SHA"
tar -xzf "$TMP/sb-arm64.tgz" -C "$TMP"
tar -xzf "$TMP/sb-x64.tgz" -C "$TMP"

cp -f "$TMP/xa/xray" "$HERE/xray-arm64"
cp -f "$TMP/xx/xray" "$HERE/xray-x86_64"
cp -f "$TMP/sing-box-$SINGBOX_VERSION-darwin-arm64/sing-box" "$HERE/sing-box-arm64"
cp -f "$TMP/sing-box-$SINGBOX_VERSION-darwin-amd64/sing-box" "$HERE/sing-box-x86_64"
chmod 755 "$HERE"/xray-* "$HERE"/sing-box-*
cp -f "$TMP/xa/geoip.dat" "$TMP/xa/geosite.dat" "$HERE/"
cp -f "$TMP/xa/LICENSE" "$HERE/LICENSE.xray-core"
cp -f "$TMP/sing-box-$SINGBOX_VERSION-darwin-arm64/LICENSE" "$HERE/LICENSE.sing-box"
echo "macOS VPN runtime ready in $HERE"
