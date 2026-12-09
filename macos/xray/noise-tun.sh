#!/bin/sh
# Noise VPN — macOS TUN helper, run as root.
#
# Installed once (one administrator prompt) to
#   /Library/PrivilegedHelperTools/noisevpn/noise-tun.sh   (root:wheel 755)
#   /Library/PrivilegedHelperTools/noisevpn/sing-box       (root:wheel 755)
# with /etc/sudoers.d/noisevpn letting the user who installed it run this
# script, and only this script, through `sudo -n` without a password. After
# that, connecting needs no password.
#
# Because any process of that user can call it, everything it does as root
# is fixed here: sing-box comes from this folder, logs/state live in the
# root-owned run/ folder, and the config is copied in and checked first.
#
# Usage (through sudo):
#   noise-tun.sh run <config.json> <stop file> <app pid>
#   noise-tun.sh restore          puts the system DNS back (after a crash)
#   noise-tun.sh check            exits 0 (lets the app test sudo access)
#
# While running it points the system DNS at the tunnel, and puts everything
# back when the stop file disappears (Disconnect), the app process exits or
# crashes, sing-box exits, or it gets TERM/INT (logout, shutdown).

# Started from the app: survive anything that hangs up on it.
trap '' HUP
umask 022
PATH=/usr/bin:/bin:/usr/sbin:/sbin
export PATH

HOME_DIR=/Library/PrivilegedHelperTools/noisevpn
BOX="$HOME_DIR/sing-box"
RUN="$HOME_DIR/run"
LOG="$RUN/sing-box.log"
PIDF="$RUN/box.pid"
SAVED="$RUN/dns.saved"
CFG="$RUN/config.json"
TAB=$(printf '\t')
TUN_DNS=172.19.0.2

say() { echo "$(date '+%H:%M:%S') $*"; }

restore_dns() {
  [ -f "$SAVED" ] || return 0
  while IFS="$TAB" read -r svc servers; do
    [ -n "$svc" ] || continue
    # $servers is unquoted on purpose: one argument per address, or "Empty".
    networksetup -setdnsservers "$svc" $servers >/dev/null 2>&1
  done < "$SAVED"
  rm -f "$SAVED"
  dscacheutil -flushcache >/dev/null 2>&1
  killall -HUP mDNSResponder >/dev/null 2>&1
  say "DNS restored"
}

set_dns() {
  : > "$SAVED"
  networksetup -listallnetworkservices 2>/dev/null | tail -n +2 | while IFS= read -r svc; do
    case "$svc" in
      ""|\**) continue ;; # disabled services start with "*"
    esac
    cur=$(networksetup -getdnsservers "$svc" 2>/dev/null | grep -E '^[0-9A-Fa-f:.]+$' | tr '\n' ' ')
    [ -n "$cur" ] || cur=Empty
    printf '%s\t%s\n' "$svc" "$cur" >> "$SAVED"
    networksetup -setdnsservers "$svc" "$TUN_DNS" >/dev/null 2>&1
  done
  dscacheutil -flushcache >/dev/null 2>&1
  killall -HUP mDNSResponder >/dev/null 2>&1
  say "system DNS -> $TUN_DNS"
}

mkdir -p "$RUN"
chown root:wheel "$RUN"
chmod 755 "$RUN"

case "$1" in
  check) exit 0 ;;
  restore) restore_dns; exit 0 ;;
  run) ;;
  *) echo "usage: noise-tun.sh run|restore|check" >&2; exit 2 ;;
esac

SRC=$2
STOP=$3
APP=$4

# The config: a regular file owned by the calling user, copied in, checked.
case "$APP" in ''|*[!0-9]*) echo "bad pid" >&2; exit 2 ;; esac
if [ ! -f "$SRC" ] || [ -L "$SRC" ]; then echo "config missing" >&2; exit 2; fi
owner=$(stat -f %u "$SRC")
if [ -n "$SUDO_UID" ] && [ "$owner" != "$SUDO_UID" ]; then echo "config not owned by caller" >&2; exit 2; fi
( umask 077; cat "$SRC" > "$CFG" ) || exit 2
# Nothing that makes sing-box write or serve files as root.
for key in log.output experimental.cache_file experimental.clash_api.external_ui; do
  if plutil -extract "$key" raw -o - "$CFG" >/dev/null 2>&1; then
    echo "config option $key is not allowed" >&2
    rm -f "$CFG"
    exit 2
  fi
done

# An earlier session that ended without cleanup (power loss) left its DNS.
restore_dns
if [ -f "$PIDF" ]; then
  old=$(cat "$PIDF" 2>/dev/null)
  case "$old" in ''|*[!0-9]*) ;; *) kill "$old" 2>/dev/null ;; esac
  rm -f "$PIDF"
fi

: > "$LOG"
"$BOX" run -c "$CFG" -D "$RUN" >> "$LOG" 2>&1 &
BP=$!
echo "$BP" > "$PIDF"
say "sing-box started ($BP)"

cleanup() {
  kill "$BP" 2>/dev/null
  i=0
  while kill -0 "$BP" 2>/dev/null && [ $i -lt 40 ]; do
    sleep 0.1
    i=$((i + 1))
  done
  kill -9 "$BP" 2>/dev/null
  restore_dns
  rm -f "$PIDF" "$CFG"
  say "stopped"
}
trap 'cleanup; exit 0' TERM INT

# Switch DNS only once the tunnel is really up.
i=0
while [ $i -lt 200 ] && kill -0 "$BP" 2>/dev/null; do
  if ifconfig 2>/dev/null | grep -q 'inet 172\.19\.0\.1 '; then
    set_dns
    break
  fi
  sleep 0.1
  i=$((i + 1))
done

while [ -f "$STOP" ] && kill -0 "$APP" 2>/dev/null && kill -0 "$BP" 2>/dev/null; do
  sleep 0.5
done
kill -0 "$BP" 2>/dev/null || say "sing-box exited"
cleanup
exit 0
