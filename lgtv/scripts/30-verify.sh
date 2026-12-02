#!/bin/sh
# 30-verify.sh -- prove the lockout is actually in place.
#
#   sh 30-verify.sh
#
# Prints PASS / FAIL / WARN per check and exits non-zero if anything FAILed.
# Read-only.
set -u
KIT_DIR=$(CDPATH='' cd -- "$(dirname -- "$0")" 2>/dev/null && pwd)
. "$KIT_DIR/common.sh" || exit 1

DEST=${DEST:-/var/lib/lg-lockout}
HOOK1=/var/lib/webosbrew/init.d/10-lg-lockout
HOOK2=/var/lib/webosbrew/init.d/50-lg-speed
PRELOAD_CONF=/var/preferences/webos-preload-manager-conf.json
APP_LIST_DIR=/var/preferences/com.webos.applicationManager/blockedSystemAppList
F=0; P=0; W=0
ok()   { P=$((P+1)); printf '  PASS  %s\n' "$*"; }
bad()  { F=$((F+1)); printf '  FAIL  %s\n' "$*"; }
meh()  { W=$((W+1)); printf '  WARN  %s\n' "$*"; }
hdr()  { printf '\n%s\n' "$*"; }

hdr "privilege / homebrew"
if [ "$(id -u 2>/dev/null)" = 0 ]; then ok "running as root"; else bad "not root (uid $(id -u))"; fi
[ -d /var/lib/webosbrew ] && ok "/var/lib/webosbrew present" || bad "Homebrew Channel not installed"
[ -d /var/lib/webosbrew/init.d ] && ok "init.d hook dir present" || bad "init.d hook dir missing"

hdr "firmware update lockout"
if [ -e /var/luna/preferences/webosbrew_block_updates ]; then
    ok "Homebrew Channel block_updates enabled"
else
    bad "block_updates flag absent (touch /var/luna/preferences/webosbrew_block_updates)"
fi
[ -x "$(rpath "$HOOK1")" ] && ok "$HOOK1 installed" || bad "$HOOK1 missing (run 10-lockdown.sh --apply)"
if [ -r /proc/mounts ] && awk '$2=="/etc/hosts"' /proc/mounts | grep -q .; then
    ok "/etc/hosts is bind-mounted ($(mounted_source /etc/hosts))"
else
    bad "/etc/hosts is not bind-mounted -- blocklist inactive"
fi
n=$(grep -c '^0\.0\.0\.0 ' /etc/hosts 2>/dev/null || echo 0)
if [ "$n" -ge 40 ]; then ok "hosts blocklist has $n entries"; else bad "only $n blocked entries in /etc/hosts"; fi
# Test real reachability, not just name resolution: busybox getent ignores
# /etc/hosts on this firmware and returns a DNS answer even when the connection
# is blackholed, which produced false FAILs.
for d in snu.lge.com su-ssl.lge.com info.lgsmartad.com nextlgsdp.com cdpbeacon.lgtvcommon.com; do
    if wget -T 3 -q -O /dev/null "http://$d/" >/dev/null 2>&1; then
        bad "$d is reachable"
    else
        ok "$d connection refused (blackholed)"
    fi
done

hdr "telemetry spool lockout"
for p in /tmp/rdxd /tmp/uploadd /var/spool/rdxd /var/spool/uploadd; do
    [ -e "$p" ] || continue
    if [ "$(mounted_source "$p")" = tmpfs ]; then ok "$p read-only tmpfs"; else meh "$p not mounted (uploadd can write)"; fi
done

hdr "settings"
for ck in option:livePlus option:livePromotion general:homePromotion general:sportsAlarm other:contentRecommendation; do
    v=$(get_setting "${ck%%:*}" "${ck#*:}" 2>/dev/null)
    case $v in
        off) ok "${ck} = off" ;;
        "")  meh "${ck} not readable on this firmware" ;;
        *)   bad "${ck} = $v (expected off)" ;;
    esac
done

hdr "preload / bloat"
c=$(rpath "$PRELOAD_CONF")
if [ -f "$c" ]; then
    for id in com.webos.app.lgchannels com.webos.app.browser; do
        if sed -n "s/.*\"$id\"[[:space:]]*:[[:space:]]*\(true\|false\).*/\1/p" "$c" | grep -q false; then
            ok "preload disabled: $id"
        else
            meh "preload not disabled in conf: $id"
        fi
    done
else
    meh "preload config not found"
fi
listf=$(ls -1 "$(rpath "$APP_LIST_DIR")"/*.json 2>/dev/null | head -n 1)
if [ -n "${listf:-}" ] && grep -q 'com.webos.app.adoverlay\|com.webos.app.acroverlay' "$listf" 2>/dev/null; then
    ok "ad/ACR apps hidden from launcher"
else
    meh "ad/ACR apps not in the blocked list (or already absent from this firmware)"
fi
[ -x "$(rpath "$HOOK2")" ] && ok "$HOOK2 installed" || meh "$HOOK2 missing (speed tweaks will not re-apply at boot)"

hdr "residual activity (warn only -- network is the real gate)"
for p in sdx admanager acr2 uploadd rdxd; do
    if ps 2>/dev/null | grep -v grep | grep -q "[ /]$p\$"; then
        meh "$p still running (should be failing to phone home; check with --kill-daemons)"
    else
        ok "$p not running"
    fi
done
if have netstat; then
    e=$(netstat -tn 2>/dev/null | awk 'NR>2 && $6=="ESTABLISHED" {print $5}' \
        | grep -Ec ':(443|80|5100)$')
    [ "${e:-0}" -le 2 ] && ok "few established outbound connections ($e)" \
        || meh "$e established outbound connections -- inspect with netstat -tnp"
fi

printf '\n%d passed, %d failed, %d warnings\n' "$P" "$F" "$W"
[ "$F" -eq 0 ] || exit 1
