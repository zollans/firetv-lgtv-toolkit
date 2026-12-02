#!/usr/bin/env bash
# debloat.sh -- trim Amazon tracking, ads and pop-ups on a Fire TV over adb. No root needed.
#
#   FIRETV=<fire-tv-ip>:5555 ./debloat.sh status     show the current values
#   FIRETV=<fire-tv-ip>:5555 ./debloat.sh apply      snapshot first, then apply
#   FIRETV=<fire-tv-ip>:5555 ./debloat.sh undo       put everything back
#   FIRETV=<fire-tv-ip>:5555 ./debloat.sh snapshot   save settings and package lists to ./backup
#
# Options (environment):
#   ANIM=0.5            animation scale; 0 is snappiest, 1.0 is stock
#   KEEP_VOICEVIEW=1    leave the VoiceView screen reader (com.amazon.logan) enabled
#
# Tested on a Fire TV Stick 4K (AFTMM), Fire OS 6.7.1.1. Every change is reversible with undo.
set -euo pipefail
cd "$(dirname "$0")"

D=${FIRETV:?set FIRETV=<fire-tv-ip>:5555 (enable ADB debugging under Settings > My Fire TV > Developer options)}
ANIM=${ANIM:-0.5}

# Packages that Fire OS lets you disable without root.
PKGS=(
    com.amazon.ceviche                # Ceviche, Amazon's event-tracking pipeline
    com.amazon.kso.blackbird          # ad bidding and sync ("Kindle Special Offers")
    com.amazon.bueller.notification   # notification and mode-switch overlays
)
[ "${KEEP_VOICEVIEW:-0}" = 1 ] || PKGS+=(com.amazon.logan)   # VoiceView; also stops Back+Menu turning it on by accident

# Fire OS refuses these ("protected package"); only DNS blocking at the router stops them.
PROTECTED="com.amazon.device.crashmanager com.amazon.device.logmanager com.amazon.device.metrics com.amazon.client.metrics com.amazon.ftvads.deeplinking"

die() { echo "debloat: $*" >&2; exit 1; }
sh_() { adb -s "$D" shell "$@" | tr -d '\r'; }

connect() {
    adb connect "$D" >/dev/null 2>&1 || true
    [ "$(adb -s "$D" shell echo ok 2>/dev/null | tr -d '\r')" = ok ] \
        || die "cannot reach $D over adb (asleep? wake the TV, or restart it if adbd is stuck)"
}

pkg_state() {
    if sh_ pm list packages -d | grep -qx "package:$1"; then echo disabled
    elif sh_ pm list packages | grep -qx "package:$1"; then echo enabled
    else echo absent; fi
}

status() {
    for k in window_animation_scale transition_animation_scale animator_duration_scale heads_up_notifications_enabled; do
        printf '  global %-32s %s\n' "$k" "$(sh_ settings get global "$k")"
    done
    printf '  secure %-32s %s\n' amz_limit_ad_tracking "$(sh_ settings get secure amz_limit_ad_tracking)"
    for p in "${PKGS[@]}" com.amazon.logan; do printf '  %-40s %s\n' "$p" "$(pkg_state "$p")"; done | sort -u
    printf '  home: %s\n' "$(sh_ cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME | tail -1)"
}

snapshot() {
    local dir; dir="backup/$(date +%Y%m%d-%H%M%S)"
    mkdir -p "$dir"
    for ns in global secure system; do sh_ settings list "$ns" > "$dir/settings-$ns.txt"; done
    sh_ pm list packages -e | sort > "$dir/packages-enabled.txt"
    sh_ pm list packages -d | sort > "$dir/packages-disabled.txt"
    echo "snapshot saved to firetv/$dir (gitignored: it holds device-specific settings)"
}

apply() {
    snapshot
    for k in window_animation_scale transition_animation_scale animator_duration_scale; do
        sh_ settings put global "$k" "$ANIM"
    done
    sh_ settings put secure amz_limit_ad_tracking 1
    sh_ settings put global heads_up_notifications_enabled 0
    for p in "${PKGS[@]}"; do
        case "$(pkg_state "$p")" in
            absent) echo "  skip $p (not installed)" ;;
            disabled) echo "  $p already disabled" ;;
            *) sh_ pm disable-user --user 0 "$p" >/dev/null && echo "  disabled $p" || echo "  could not disable $p" ;;
        esac
    done
    echo "not touched (Fire OS protects them): $PROTECTED"
    echo "left alone on purpose: com.amazon.cardinal (Alexa Video Player, needed for Alexa voice playback)"
    status
}

undo() {
    sh_ settings put global window_animation_scale 1.0
    sh_ settings put global transition_animation_scale 1.0
    sh_ settings delete global animator_duration_scale >/dev/null
    sh_ settings put secure amz_limit_ad_tracking 0
    sh_ settings put global heads_up_notifications_enabled 1
    for p in "${PKGS[@]}" com.amazon.logan; do sh_ pm enable "$p" >/dev/null 2>&1 && echo "  enabled $p" || true; done
    status
}

connect
case "${1:-}" in
    status) status ;;
    apply) apply ;;
    undo) undo ;;
    snapshot) snapshot ;;
    *) sed -n '2,14p' "$0" | sed 's/^# \{0,1\}//'; exit 1 ;;
esac
