#!/bin/sh
# 20-speed.sh -- make webOS menus feel less like wading through treacle.
#
#   sh 20-speed.sh                 # plan only
#   sh 20-speed.sh --apply         # do it
#   sh 20-speed.sh --apply --aggressive   # also hide promo/launcher tiles
#
# What actually costs you time on webOS (in order of impact):
#   1. the launcher waiting on ad/recommendation/telemetry calls before it
#      paints -- 10-lockdown.sh turns those into instant 0.0.0.0 failures,
#      which is the single biggest win
#   2. apps the preload manager keeps resident whether you use them or not
#      (LG Channels, browser) -- this script turns that off
#   3. ACR / ad-overlay apps burning CPU in the background -- killed here
#      plus 10-lockdown.sh
#   4. home-screen promotions and "nudge" surfaces that fetch on every wake
#   5. low free storage / a large app inventory
#
# Reversible: the blocked-app list is LG's own per-region mechanism, the
# preload change is a luna setting plus its config file, and every file this
# touches is backed up first.
set -u
KIT_DIR=$(CDPATH='' cd -- "$(dirname -- "$0")" 2>/dev/null && pwd)
. "$KIT_DIR/common.sh" || exit 1

DEST=${DEST:-/var/lib/lg-speed}
HBC_INITD=/var/lib/webosbrew/init.d
[ -n "$ROOT" ] && { DEST="$ROOT$DEST"; HBC_INITD="$ROOT$HBC_INITD"; }
HOOK=$HBC_INITD/50-lg-speed
STATE=$DEST/state/applied
APP_LIST_DIR=/var/preferences/com.webos.applicationManager/blockedSystemAppList
PRELOAD_CONF=/var/preferences/webos-preload-manager-conf.json
PRELOAD_SVC=luna://com.webos.service.preloadmanager
SAM_SVC=luna://com.webos.service.applicationmanager
APP_BASES="/media/system/apps/usr/palm/applications /usr/palm/applications /mnt/otncabi/usr/palm/applications /mnt/otycabi/usr/palm/applications"
REGION=${WEBOS_REGION:-USA}

APPLY=0; AGGRESSIVE=0; NO_PRELOAD=0; NO_HOOK=0; BOOT=0
while [ $# -gt 0 ]; do
    case $1 in
        --apply)       APPLY=1 ;;
        --aggressive)  AGGRESSIVE=1 ;;
        --no-preload)  NO_PRELOAD=1 ;;
        --no-hook)     NO_HOOK=1 ;;
        --boot)        BOOT=1; APPLY=1; NO_HOOK=1 ;;
        -h|--help)     sed -n '2,26p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *)             die "unknown option: $1" ;;
    esac
    shift
done
[ "$APPLY" = 1 ] && DRY_RUN=0

# Never hide these: each one is known to break the TV's own UI if it vanishes.
PROTECTED_IDS='
com.webos.app.livetv com.webos.app.home com.webos.app.launcher
com.palm.app.settings com.webos.app.settings com.webos.app.quicksettings
com.webos.app.firstuse com.webos.app.eula com.webos.app.webapphost
com.webos.app.container container com.webos.app.inputcommon inputcommon
com.webos.app.inputlist com.webos.app.notificationcenter com.webos.app.browser
com.webos.app.mediaplayer com.webos.app.mvpd com.webos.app.install
com.webos.app.screensaver com.webos.app.volume com.webos.app.epg
com.webos.app.tvguide com.webos.app.hdmi1 com.webos.app.hdmi2
com.webos.app.hdmi3 com.webos.app.hdmi4 org.webosbrew.hbchannel
com.tvweb.dashboard com.tvweb.home
'

# Default: background ad/ACR machinery + the update-nag app. No visible tile
# is lost, so this is the safe set.
IDS_DEFAULT='
com.webos.app.acrcomponent
com.webos.app.acroverlay
com.webos.app.adoverlay
com.webos.app.adoverlayex
com.webos.app.adhdmi1
com.webos.app.adhdmi2
com.webos.app.adhdmi3
com.webos.app.adhdmi4
com.webos.app.fooddelivery
com.webos.app.fooddeliveryex
com.webos.app.overlaymembership
com.webos.app.videoads
com.webos.app.renewupdate
com.webos.app.remoteservice
'
# Aggressive: also the promotional launcher surfaces.
IDS_PROMO='
com.webos.app.lgchannels
com.webos.app.channelplus
com.webos.app.discovery
com.webos.app.sportsevent
com.webos.app.accuweather
com.webos.app.today
com.webos.app.livedmost
com.webos.app.premium
com.webos.app.quicklinkcopilot
'
# Settings to turn off: promos, nudges, sports alerts, recommendations.
SPEED_SETTINGS="
general:sportsAlarm
general:aiNudge
general:screenSaverAd
general:launchEulaByHome
option:webOSPromotionVideo
option:promotionStreamer
other:contentRecommendation
"
# netflix: on 2026-12-01 the preload manager relaunched it every 7 s from boot
# onwards (34 attempts in 6 minutes) and every attempt failed.
PRELOAD_OFF_IDS="com.webos.app.lgchannels com.webos.app.browser netflix"

# Not done: keeping Settings resident. Measured 2026-12-01, the full Settings
# app (com.palm.app.settings, a WAM web app) opens in ~6 s after power-on and
# ~3-4 s every later time, because exiting tears it down. Adding it to
# com.webos.applicationManager.keepAliveApps via configd setConfigs at boot was
# accepted but changed nothing (SAM reads that list only at startup), and LG
# disables WAM's local code cache in the read-only webapp-mgr.sh.

note() { # append to the rollback state file (state dir is created lazily)
    [ "$DRY_RUN" = "1" ] && return 0
    mkdir -p "$(dirname "$STATE")" 2>/dev/null || return 0
    printf '%s\n' "$*" >> "$STATE" 2>/dev/null || true
}
step() { printf '\n== %s\n' "$*"; }

mem_avail() { awk '/^MemAvailable/ { print $2; exit }' /proc/meminfo 2>/dev/null; }

# --- settings --------------------------------------------------------------
do_settings() {
    for ck in $SPEED_SETTINGS; do
        sec=${ck%%:*}; key=${ck#*:}
        cur=$(get_setting "$sec" "$key" 2>/dev/null)
        [ -n "$cur" ] || { log "  skip $sec/$key (absent on this firmware)"; continue; }
        [ "$cur" = off ] && { log "  $sec/$key already off"; continue; }
        if [ "$DRY_RUN" = 1 ]; then log "  DRY: $sec/$key $cur -> off"; continue; fi
        if set_setting "$sec" "$key" off; then
            log "  $sec/$key: $cur -> off"; note "setting $sec $key $cur"
        else
            warn "  $sec/$key refused (firmware may spell it differently)"
        fi
    done
}

# --- preload manager -------------------------------------------------------
wait_preload() {
    _i=0
    while [ "$_i" -lt 20 ]; do
        luna "$PRELOAD_SVC/getPreloadPolicy" '{}' >/dev/null 2>&1 && return 0
        _i=$((_i + 1)); sleep 1
    done
    return 1
}

do_preload() {
    have luna-send || { warn "no luna-send: skipping preload changes"; return 0; }
    wait_preload || { warn "preload manager not responding; skipping"; return 0; }
    for id in $PRELOAD_OFF_IDS; do
        if [ "$DRY_RUN" = 1 ]; then log "  DRY: preload off $id"; continue; fi
        if luna "$PRELOAD_SVC/setPreloadPolicy" \
            "{\"application\":{\"id\":\"$id\",\"isEnabled\":false}}" >/dev/null; then
            log "  preload off: $id"; note "preload $id"
        else
            warn "  preload off refused: $id"
        fi
        # mirror into the persisted allowedApps map
        _c=$(rpath "$PRELOAD_CONF")
        if [ -f "$_c" ]; then
            backup_once "$PRELOAD_CONF" || true
            _re=$(printf '%s' "$id" | sed 's/\./\\./g')
            sed_replace "s/\(\"$_re\"[[:space:]]*:[[:space:]]*\)true/\1false/" "$_c" \
                && log "  persisted preload=false in $(basename "$PRELOAD_CONF")"
        fi
        # close it now if it is resident and not on screen
        _fg=$(luna "$SAM_SVC/getForegroundAppInfo" '{}' 2>/dev/null)
        case $_fg in
            *"\"appId\":\"$id\""*) : ;;
            *) luna "$SAM_SVC/closeByAppId" "{\"id\":\"$id\"}" >/dev/null 2>&1 ;;
        esac
    done
}

# --- blocked system app list ----------------------------------------------
app_present() { # <id>
    for base in $APP_BASES; do
        [ -f "$(rpath "$base/$1/appinfo.json")" ] && return 0
    done
    return 1
}

pick_list_file() {
    _d=$(rpath "$APP_LIST_DIR")
    if [ -d "$_d" ]; then
        for f in "$_d"/*.json; do [ -e "$f" ] && { printf '%s' "$f"; return 0; }; done
    fi
    printf '%s/%s.json' "$_d" "$REGION"
}

read_ids() { ids_from_list "$1"; }

write_ids() { # <file> <ids...>
    _f=$1; shift
    _body=""
    for i in "$@"; do
        [ -n "$i" ] || continue
        if [ -n "$_body" ]; then _body="$_body,\"$i\""; else _body="\"$i\""; fi
    done
    printf '{"blocked_system_applist":[%s]}\n' "$_body" > "$_f.tmp.$$" \
        && mv -f "$_f.tmp.$$" "$_f"
}

do_hide() {
    _ids=$IDS_DEFAULT
    [ "$AGGRESSIVE" = 1 ] && _ids="$_ids $IDS_PROMO"
    _file=$(pick_list_file)
    _existing=$(read_ids "$_file" | tr '\n' ' ')
    _add=""
    for id in $_ids; do
        case " $PROTECTED_IDS " in *" $id "*) continue ;; esac
        app_present "$id" || continue
        case " $_existing " in *" $id "*) continue ;; esac
        _add="$_add $id"
    done
    if [ -z "$_add" ]; then log "  nothing new to hide"; return 0; fi
    if [ "$DRY_RUN" = 1 ]; then
        for id in $_add; do log "  DRY: hide $id"; done
        return 0
    fi
    need_dir "$APP_LIST_DIR"
    backup_once "${_file#$ROOT}" || true
    # shellcheck disable=SC2086
    write_ids "$_file" $_existing $_add || { warn "cannot write $_file"; return 1; }
    log "  hid:$(printf '%s' "$_add")"
    for id in $_add; do note "hidden $id"; done
}

# ---------------------------------------------------------------------------
step "preconditions"
require_root
[ -n "$ROOT" ] || have luna-send || warn "no luna-send: settings/preload steps will be skipped"

before=$(mem_avail)
[ -n "$before" ] && log "MemAvailable before: ${before} kB"

step "promo / nudge / recommendation settings"
do_settings

if [ "$NO_PRELOAD" = 0 ]; then
    step "stop preloading unused apps"
    do_preload
fi

step "hide background ad/ACR apps"
do_hide

step "storage headroom"
# / is the read-only squashfs and always reads 100%; apps and data live on /var
df -k /var 2>/dev/null | awk 'NR==2 { used=$3; total=$2; free=$4; pct=int(used*100/total);
    printf "  /var %s%% used, %s kB free\n", pct, free;
    if (pct > 90) print "  WARN: under 10% free -- webOS gets sluggish. Remove apps/media." }'

if [ "$NO_HOOK" = 0 ]; then
    step "boot persistence"
    if [ "$DRY_RUN" = 1 ]; then
        log "DRY: would install $HOOK"
    else
        mkdir -p "$HBC_INITD" "$DEST" 2>/dev/null || die "cannot create hook dirs"
        cp "$0" "$DEST/lg-speed.sh" 2>/dev/null || die "cannot copy script"
        # the copied script sources common.sh from its own directory
        cp "$KIT_DIR/common.sh" "$DEST/common.sh" 2>/dev/null || die "cannot copy common.sh"
        chmod 0755 "$DEST/lg-speed.sh"
        cat > "$HOOK" <<EOF
#!/bin/sh
# lg-tv speed: re-assert preload/settings after boot.
sleep 8
[ -x "$DEST/lg-speed.sh" ] && "$DEST/lg-speed.sh" --boot >>"$DEST/boot.log" 2>&1
exit 0
EOF
        chmod 0755 "$HOOK" || die "cannot chmod $HOOK"
        log "installed $HOOK"
        note "hook $HOOK"
    fi
fi

after=$(mem_avail)
[ -n "$after" ] && log "MemAvailable after: ${after} kB (a reboot makes this comparison honest)"

cat <<'EOF'

Manual toggles worth doing in Settings (no script can set these reliably):
  * General > Devices > TV Management > Quick Start+      -> OFF
      (faster boot is an illusion you pay for with an always-on network stack;
       with it off the set is quieter and still boots fine)
  * General > Live Plus (ACR)                             -> OFF
  * General > Home Settings > Home Promotion              -> OFF
  * General > AI / Voice Recognition                      -> OFF if unused
  * uninstall store apps you never open, and keep >10% storage free
EOF
