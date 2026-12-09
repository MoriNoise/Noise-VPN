<p align="center">
  <img src="docs/social-preview.png" alt="Noise VPN — free V2Ray / Xray VPN client for Windows, Android and macOS" width="100%">
</p>

<h1 align="center">Noise VPN</h1>

<p align="center">
  <b>Free and open-source VPN client for Windows, Android, macOS and iOS.</b><br>
  V2Ray / Xray core · VLESS (Reality, XHTTP) · VMess · Trojan · Shadowsocks · Hysteria2 · WireGuard<br>
  <b>نویز وی‌پی‌ان</b> — فیلترشکن رایگان و متن‌باز برای ویندوز، اندروید و مک
</p>

<p align="center">
  <a href="https://github.com/MoriNoise/Noise-VPN/releases/latest"><img src="https://img.shields.io/github/v/release/MoriNoise/Noise-VPN?label=download&color=3b82f6" alt="Latest release"></a>
  <a href="https://github.com/MoriNoise/Noise-VPN/releases"><img src="https://img.shields.io/github/downloads/MoriNoise/Noise-VPN/total?color=22c55e" alt="Downloads"></a>
  <img src="https://img.shields.io/badge/platforms-Windows%20%7C%20Android%20%7C%20macOS%20%7C%20iOS-64748b" alt="Platforms">
  <a href="https://github.com/MoriNoise/Noise-VPN/stargazers"><img src="https://img.shields.io/github/stars/MoriNoise/Noise-VPN?style=flat&color=f59e0b" alt="Stars"></a>
</p>

<p align="center">
  <a href="#download">Download</a> ·
  <a href="#features">Features</a> ·
  <a href="#screenshots">Screenshots</a> ·
  <a href="#فارسی">فارسی</a> ·
  <a href="#build-from-source">Build from source</a>
</p>

---

## Download

Get the newest build from **[Releases → Latest](https://github.com/MoriNoise/Noise-VPN/releases/latest)**.

| Platform | File | Notes |
| --- | --- | --- |
| 🪟 **Windows 10 / 11** (x64) | `noise_vpn_windows_setup_<build>.exe` | One installer for install and update. VPN (TUN) mode needs administrator rights; the app asks for them. |
| 🤖 **Android 6.0+** | `noise_vpn_android_build_<build>.apk` | Allow "install unknown apps" for your browser or file manager. |
| 🍎 **macOS 13+** (Apple Silicon & Intel) | `noise_vpn_mac_installer_<build>.pkg` | If macOS blocks it: System Settings → Privacy & Security → **Open Anyway**. VPN (TUN) mode asks for your Mac password on connect. |
| 📱 **iOS 15+** | — | Build from source with Xcode (see below). |

The app checks GitHub for new builds by itself. On Windows it downloads, verifies and installs the update in one click, then opens again; your settings and servers are kept.

## Features

**Protocols and imports**
- VLESS (Reality, XHTTP, TCP, WS, gRPC), VMess, Trojan, Shadowsocks, SOCKS, Hysteria2 and WireGuard, on the Xray core.
- Import share links, subscription URLs, WireGuard `.conf`, raw Xray JSON, sing-box JSON and Clash YAML — paste them, or **scan a QR code** (camera or a picture) on Android, iOS and macOS.
- Show any config or subscription as a QR code to move it to your phone.

**Connecting**
- **VPN (TUN)** for every app, or **Proxy only** (local SOCKS5 `127.0.0.1:8142`), switched right on the home screen.
- Windows: fast **sing-box** TUN engine (connects in seconds, restarts itself if it stops) or flutter_vless with a **kill switch**.
- **Gaming mode / split tunnel (Windows):** send only Discord or chosen games through the VPN and keep the rest of Windows direct — or the other way round. Pick the `.exe` from a file dialog or from the running programs. Presets for Discord, Telegram, Valorant/Riot, Steam and Spotify.
- **Per-app proxy (Android):** all apps, only selected apps, or all except selected.
- **Fastest location** picks the server with the lowest real ping.

**Subscriptions and ping**
- Subscriptions with data usage and expiry, auto-update on the panel's schedule or your own.
- Real ping through each server's own config (not a TCP ping), all servers at once like v2rayNG and Happ.
- Test ping per subscription; fold subscriptions you don't use.

**Routing and privacy**
- Bypass Iranian sites, block ads, bypass LAN, TLS fragment against SNI filtering.
- DNS: Cloudflare, Google, Quad9, AdGuard or your own (TCP, DoH, …).
- Auto-reconnect with attempts and longest pause, Android Always-on, Apple On Demand.
- Diagnostics log that never contains configs or passwords.

**App**
- English and Persian (فارسی), light and dark themes, accent colours and a glass look.
- Built for desktop and phone layouts.

## Screenshots

| Home | Proxy mode |
| --- | --- |
| ![Noise VPN home screen on Windows](docs/screenshots/home-en.png) | ![Noise VPN proxy only mode with the local SOCKS5 address](docs/screenshots/proxy-mode.png) |
| **خانه (فارسی)** | **سرورها** |
| ![نویز وی‌پی‌ان - صفحه اصلی](docs/screenshots/home-fa.png) | ![نویز وی‌پی‌ان - لیست سرورها و تست پینگ](docs/screenshots/servers-fa.png) |

## فارسی

**نویز وی‌پی‌ان (Noise VPN)** یه فیلترشکن رایگان و متن‌بازه برای ویندوز، اندروید، مک و iOS که با هسته‌ی Xray کار می‌کنه و کانفیگ‌های V2Ray رو پشتیبانی می‌کنه: VLESS و Reality، VMess، Trojan، Shadowsocks، Hysteria2 و WireGuard.

- **دانلود:** آخرین نسخه رو از [صفحه‌ی Releases](https://github.com/MoriNoise/Noise-VPN/releases/latest) بگیر. ویندوز فایل `setup.exe`، اندروید فایل `apk` و مک فایل `pkg`.
- **اشتراک (ساب) و کانفیگ:** لینک ساب یا کانفیگ رو بچسبون یا QR رو اسکن کن. حجم و تاریخ انقضای اشتراک نشون داده می‌شه و خودکار به‌روز می‌شه.
- **پینگ واقعی:** پینگ هر سرور با یه درخواست واقعی از داخل همون کانفیگ گرفته می‌شه، همه‌ی سرورها با هم. «سریع‌ترین لوکیشن» خودش کم‌پینگ‌ترین رو انتخاب می‌کنه.
- **حالت VPN یا فقط پروکسی:** از همون صفحه‌ی اصلی عوض می‌شه.
- **حالت گیمینگ (ویندوز):** فقط دیسکورد یا بازی‌هایی که خودت انتخاب می‌کنی از VPN رد بشن و بقیه‌ی ویندوز مستقیم باشه.
- **عبور سایت‌های ایرانی، مسدود کردن تبلیغات، Fragment** برای دور زدن فیلتر SNI.
- **آپدیت خودکار:** روی ویندوز با یه کلیک دانلود و نصب می‌شه و تنظیمات سر جاش می‌مونه.

## FAQ

**Windows says "Windows protected your PC".** The installer isn't code-signed yet. Click **More info → Run anyway**.

**VPN (TUN) mode says it needs administrator rights.** Press **Restart as administrator** in the app, or use **Proxy only**, which doesn't need it.

**Android won't install the update over the old version.** Builds before the fixed release key were signed with a random key. Uninstall once and install the new APK; updates install over it from then on.

**Is it free?** Yes. Noise VPN is a client: bring your own server or subscription.

## Build from source

```bash
flutter pub get
flutter run
```

Use the Flutter version in `.fvmrc` / the CI workflow (3.44.5). Preview the phone layout on desktop with `--dart-define=FORM_FACTOR=phone`.

### Windows

The VPN runtime lives in `windows/xray/` and CMake copies it next to the exe:

| File | Source |
| --- | --- |
| `xray.exe`, `geoip.dat`, `geosite.dat` | flutter_vless release `xray-windows-v26.10.31-r2` (SHA-256 checked) |
| `tun2socks.exe`, `wintun.dll` | flutter_vless example app |
| `sing-box.exe` | sing-box 1.14.4 official release (fast TUN engine) |

Debug builds run without elevation (proxy mode works; start your IDE as administrator to test TUN). Release builds ask for administrator. The installer is built with Inno Setup from `windows/installer/noisevpn.iss`.

### Android

`minSdk` 23. Release signing uses one fixed key from GitHub Secrets; create it once with:

```powershell
powershell -ExecutionPolicy Bypass -File android\make-release-key.ps1
```

Without the key, release builds are signed with the debug key.

### macOS (needs a Mac with Xcode)

```bash
flutter pub get
flutter run -d macos
```

No Apple Developer account is needed. VPN (TUN) mode doesn't use a Network
Extension: like on Windows, Xray runs the server config behind a private local
SOCKS port (bound to the real network interface) and sing-box owns the `utun`
device, routes and DNS. sing-box needs root, so the first connect installs a
small helper with one administrator prompt:

- `/Library/PrivilegedHelperTools/noisevpn/` — `sing-box` and `noise-tun.sh`, root-owned
- `/etc/sudoers.d/noisevpn` — lets your user run that one script with `sudo -n`

After that, connecting and disconnecting never ask for a password (again only
when an update changes the helper). The helper points the system DNS at the
tunnel and restores it when you disconnect, quit, or the app crashes. To remove
it: `sudo rm -rf /Library/PrivilegedHelperTools/noisevpn /etc/sudoers.d/noisevpn`.

The runtime lives in `macos/xray/` (like `windows/xray/`), one file per
architecture: `xray-arm64`, `xray-x86_64`, `sing-box-arm64`, `sing-box-x86_64`,
`geoip.dat`, `geosite.dat` (a universal sing-box is over GitHub's 100 MB file
limit). The Runner build phase **Bundle VPN runtime** runs
`macos/xray/bundle_runtime.sh`, which merges them into universal binaries with
`lipo` and copies them into the app. `macos/xray/fetch_runtime.sh --force`
downloads them again (SHA-256 pinned). The helper is installed from a copy outside
the app bundle, so it also works for a debug build in ~/Documents (which macOS
hides from root shells).

| In `noisevpn.app/Contents` | Source |
| --- | --- |
| `MacOS/xray`, `Resources/xray/geoip.dat`, `geosite.dat` | Xray-core v26.11.9 official release |
| `MacOS/sing-box` | sing-box 1.14.4 official release |
| `Resources/xray/noise-tun.sh` | this repo |

The app is not sandboxed (a sandboxed app can't start these processes).
Proxy mode still uses flutter_vless.

### iOS (needs a Mac with Xcode and a real iPhone)

`Runner` already has its entitlements and the Keychain group. Add the Packet Tunnel target in Xcode:

1. `flutter pub get`, `flutter build ios --config-only`, open `ios/Runner.xcworkspace`.
2. **File → New → Target… → Network Extension**, name `XrayTunnel`, Swift, Provider Type **Packet Tunnel**.
3. Replace the files Xcode created in `ios/XrayTunnel/` with those in `ios/XrayTunnel_template/`, then delete the template folder.
4. `XrayTunnel` target: iOS **15.0**, Bundle ID `com.noise.vpn.noisevpn.XrayTunnel`, Code Signing Entitlements `XrayTunnel/XrayTunnel.entitlements`, and add the local package `ios/Flutter/ephemeral/Packages/.packages/flutter_vless-1.1.7` (product **flutter-vless-tunnel-support**, to `XrayTunnel` only).
5. Select your Team on both targets; both need **App Groups** (`group.com.noise.vpn.noisevpn`) and **Network Extensions** (Packet Tunnel).
6. Run on a real iPhone.

### Releases

Every push to `main` builds Windows (`setup.exe`), Android (`.apk`) and macOS (`.pkg`) in GitHub Actions and publishes them as release `build-<number>`. The app uses that number to find updates.

## Credits

- [flutter_vless](https://pub.dev/packages/flutter_vless) (MIT) — the VPN engine bridge.
- [Xray-core](https://github.com/XTLS/Xray-core) (MPL-2.0) — the proxy core.
- [sing-box](https://github.com/SagerNet/sing-box) (GPL-3.0) — the fast Windows TUN engine, shipped unmodified with its license.
- [mobile_scanner](https://pub.dev/packages/mobile_scanner), [qr_flutter](https://pub.dev/packages/qr_flutter) — QR codes.

If Noise VPN helps you, a ⭐ on GitHub helps other people find it.
