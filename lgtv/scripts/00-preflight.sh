#!/bin/sh
# 00-preflight.sh -- read-only inventory of an LG webOS TV.
#
# Changes nothing. Safe to run on a stock TV. Produces a short report that
# decides which root path is viable and what the lockout will look like.
#
#   ssh root@<tv-ip> 'sh -s' < 00-preflight.sh
#   # or paste it in via telnet / a dev-mode shell
#
# Deliberately does NOT print serial numbers, MAC addresses or device IDs.
set -u
KIT_DIR=$(CDPATH='' cd -- "$(dirname -- "$0")" 2>/dev/null && pwd)
[ -f "$KIT_DIR/common.sh" ] && . "$KIT_DIR/common.sh" || {
    log() { printf '[lg-tv] %s\n' "$*"; }
    warn() { printf '[lg-tv] WARN: %s\n' "$*" >&2; }
}

hr() { printf -- '--- %s\n' "$*"; }

hr "identity"
sysinfo=$(luna luna://com.webos.service.tv.systemproperty/getSystemInfo \
    '{"keys":["modelName","firmwareVersion","sdkVersion","boardType","webosVersion"]}' 2>/dev/null)
model=$(printf '%s' "$sysinfo" | json_val modelName)
fw=$(printf '%s' "$sysinfo" | json_val firmwareVersion)
sdk=$(printf '%s' "$sysinfo" | json_val sdkVersion)
board=$(printf '%s' "$sysinfo" | json_val boardType)
wver=$(printf '%s' "$sysinfo" | json_val webosVersion)
[ -n "$model" ] || model=$(cat /etc/tvmodel 2>/dev/null)
printf 'model          : %s\n' "${model:-unknown}"
printf 'firmware       : %s\n' "${fw:-unknown}"
printf 'sdk/webOS ver  : %s / %s\n' "${sdk:-?}" "${wver:-?}"
printf 'board (OTAID)  : %s\n' "${board:-unknown}"
printf 'region         : %s\n' "${WEBOS_REGION:-see Settings > General > Location}"

hr "privilege + homebrew"
printf 'uid            : %s (%s)\n' "$(id -u 2>/dev/null)" \
    "$([ "$(id -u 2>/dev/null)" = 0 ] && echo root || echo 'unprivileged')"
[ -d /var/lib/webosbrew ] && printf 'webosbrew dir  : yes\n' || printf 'webosbrew dir  : no (not rooted)\n'
if [ -d /media/developer/apps/usr/palm/services/org.webosbrew.hbchannel.service ]; then
    printf 'homebrew chan. : installed\n'
else
    printf 'homebrew chan. : not installed\n'
fi
[ -e /var/luna/preferences/devmode_enabled ] && printf 'devmode marker : present (uninstall Dev Mode app before any reboot once rooted!)\n'
[ -d /var/lib/webosbrew/init.d ] && printf 'init.d hooks   : %s file(s)\n' "$(ls -1 /var/lib/webosbrew/init.d 2>/dev/null | wc -l | tr -d ' ')"
[ -f /var/luna/preferences/webosbrew_failsafe ] && \
    warn "HOMEBREW FAILSAFE FLAG SET -- init.d hooks will NOT run at boot until it is removed"

hr "resources"
awk '/^MemTotal|^MemAvailable|^SwapTotal/ { printf "%-14s: %s kB\n", $1, $2 }' /proc/meminfo 2>/dev/null
df -k / /var /tmp 2>/dev/null | sed 's/^/  /'
printf 'uptime/load    : %s %s\n' "$(cut -d. -f1 /proc/uptime 2>/dev/null)s" "$(cut -d' ' -f1-3 /proc/loadavg 2>/dev/null)"
printf 'kernel         : %s\n' "$(uname -r 2>/dev/null)"

hr "update state"
if [ -e /var/luna/preferences/webosbrew_block_updates ]; then
    printf 'hb block_updates: ENABLED\n'
else
    printf 'hb block_updates: off\n'
fi
for f in /var/luna/preferences/webosbrew_block_updates_extra_off; do
    [ -e "$f" ] && printf 'extra block off : %s\n' "$f"
done

hr "consent / ACR markers"
for f in /var/luna/preferences/eula /var/luna/preferences/option /var/luna/preferences/general; do
    if [ -r "$f" ]; then
        printf '%s : %s bytes\n' "$f" "$(wc -c < "$f" | tr -d ' ')"
    else
        printf '%s : (absent)\n' "$f"
    fi
done
[ -e /mnt/lg/cmn_data/acr/data/eula_disallowed_rebooted ] && printf 'ACR opt-out    : marker present\n' || printf 'ACR opt-out    : no marker\n'

hr "lg services running"
for p in sdx admanager acr2 uploadd rdxd faultmanager care365 remotelogger; do
    if ps 2>/dev/null | grep -v grep | grep -q "[ /]$p\$"; then
        printf '  running : %s\n' "$p"
    fi
done

hr "network"
printf 'resolv.conf    : %s\n' "$(grep -h '^nameserver' /etc/resolv.conf 2>/dev/null | tr '\n' ' ')"
ss -tn 2>/dev/null | awk 'NR>1 && ($5 ~ /:443$|:80$|:5100$/) { print "  out " $5 }' | head -20 \
    || netstat -tn 2>/dev/null | awk 'NR>2 && ($5 ~ /:443$|:80$/) { print "  out " $5 }' | head -20
printf 'hosts entries  : %s line(s)\n' "$(wc -l < /etc/hosts 2>/dev/null | tr -d ' ')"
if [ -r /proc/mounts ] && awk '$2=="/etc/hosts"' /proc/mounts | grep -q .; then
    printf 'hosts mounted  : yes (bind mount already active)\n'
else
    printf 'hosts mounted  : no\n'
fi
printf 'ota readable   : '
if resolves snu.lge.com; then echo "yes (unblocked)"; else echo "no (blocked or no DNS)"; fi
printf 'telemetry      : '
if resolves info.lgsmartad.com; then echo "resolves (unblocked)"; else echo "blocked/unresolvable"; fi

hr "verdict"
major=$(printf '%s' "${wver:-$sdk}" | sed -n 's/^\([0-9][0-9]*\).*/\1/p')
case ${major:-} in
    1[01]|10|11)
        printf 'webOS %s.x (2025/2026 models).\n' "$major"
        printf '  faultmanager: patched on essentially all firmware.\n'
        printf '  SlopBro     : only firmware built before 2026-10-10.\n'
        printf '  => Check cani.rootmy.tv, then try SlopBro. If it fails, use the\n'
        printf '     no-root path in README (network block + manual toggles).\n' ;;
    9)
        printf 'webOS 24 (9.x).\n'
        printf '  faultmanager: patched on current firmware.\n'
        printf '  SlopBro     : works up to firmware ~2026-10-10.\n' ;;
    5|6|7|8)
        printf 'webOS %s.x.\n' "$major"
        printf '  faultmanager: patched on the latest firmware for nearly all models.\n'
        printf '  SlopBro     : best bet if the firmware predates 2026-10-10.\n'
        printf '  dejavuln    : patches rolling out, may work on this build.\n' ;;
    4)
        printf 'webOS 4.x -- likely still rootable (faultmanager, largely unpatched).\n' ;;
    3)
        printf 'webOS 3.5 -- use dejavuln-autoroot (faultmanager does not cover 3.5).\n' ;;
    *)
        printf 'Version not detected. Read it from Settings > General > About This TV,\n'
        printf 'then check https://cani.rootmy.tv for the exact model + firmware.\n' ;;
esac
printf '\nNext: https://cani.rootmy.tv (model + firmware), then README phase 1.\n'
