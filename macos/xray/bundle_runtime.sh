#!/bin/bash
# Xcode build phase (Runner → "Bundle VPN runtime"): puts the macOS TUN engine
# into the built app.
#
#   noisevpn.app/Contents/MacOS/xray            Xray-core, universal
#   noisevpn.app/Contents/MacOS/sing-box        sing-box, universal
#   noisevpn.app/Contents/Resources/xray/       geoip.dat, geosite.dat, noise-tun.sh
#
# macos/xray/ holds one file per architecture (like windows/xray, committed);
# they're merged into universal binaries here. fetch_runtime.sh restores them
# when missing.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

need=(xray-arm64 xray-x86_64 sing-box-arm64 sing-box-x86_64 geoip.dat geosite.dat)
missing=0
for f in "${need[@]}"; do
  [ -f "$HERE/$f" ] || missing=1
done
if [ "$missing" = 1 ]; then
  echo "note: macOS VPN runtime missing in macos/xray, downloading it"
  /bin/bash "$HERE/fetch_runtime.sh"
fi

: "${TARGET_BUILD_DIR:?run from Xcode}"
: "${CONTENTS_FOLDER_PATH:?run from Xcode}"
APP="$TARGET_BUILD_DIR/$CONTENTS_FOLDER_PATH"
mkdir -p "$APP/MacOS" "$APP/Resources/xray"

for f in xray sing-box; do
  rm -f "$APP/MacOS/$f"
  /usr/bin/lipo -create "$HERE/$f-arm64" "$HERE/$f-x86_64" -output "$APP/MacOS/$f"
  chmod 755 "$APP/MacOS/$f"
  # Apple Silicon refuses to run unsigned code. Xcode signs the app itself
  # afterwards; the helpers get their own ad-hoc signature here.
  /usr/bin/codesign --force --sign - "$APP/MacOS/$f"
done
for f in geoip.dat geosite.dat noise-tun.sh; do
  cp -f "$HERE/$f" "$APP/Resources/xray/$f"
done
chmod 755 "$APP/Resources/xray/noise-tun.sh"
echo "macOS VPN runtime bundled into $APP"
