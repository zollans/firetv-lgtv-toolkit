#!/usr/bin/env bash
# wolf-home.sh -- make Wolf Launcher the Fire TV's home screen, and get out of trouble with it.
#
#   FIRETV=<fire-tv-ip>:5555 ./wolf-home.sh status            which app answers HOME
#   FIRETV=<fire-tv-ip>:5555 ./wolf-home.sh install <wolf.apk>
#   FIRETV=<fire-tv-ip>:5555 ./wolf-home.sh set               make Wolf the HOME activity
#   FIRETV=<fire-tv-ip>:5555 ./wolf-home.sh unstick           break the Wolf <-> Settings loop
#   FIRETV=<fire-tv-ip>:5555 ./wolf-home.sh undo              hand HOME back to Amazon's launcher
#
# On Fire OS 6.7 Amazon's home starter (com.amazon.firehomestarter) can take HOME back.
# Hiding it and disabling the stock launcher needs root once; see boot-actions.example.sh.
# Package state persists, so after that one root run Wolf stays home with no root at all.
#
# NEVER open android.settings.SETTINGS (Amazon's top-level Settings) with Wolf as home:
# Wolf and Amazon's settings stub bounce HOME/SETTINGS about ten times a second. `unstick`
# force-stops Wolf repeatedly and presses HOME until it settles.
set -euo pipefail

D=${FIRETV:?set FIRETV=<fire-tv-ip>:5555}
WOLF_PKG=com.wolf.firelauncher
WOLF=$WOLF_PKG/.screens.launcher.LauncherActivity
STOCK=com.amazon.tv.launcher/.ui.HomeActivity_vNext

die() { echo "wolf-home: $*" >&2; exit 1; }
sh_() { adb -s "$D" shell "$@" | tr -d '\r'; }
adb connect "$D" >/dev/null 2>&1 || true
[ "$(adb -s "$D" shell echo ok 2>/dev/null | tr -d '\r')" = ok ] || die "cannot reach $D over adb (asleep? wake the TV first)"

home() { sh_ cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME | tail -1; }

# "hidden" = still on the device (pm list packages -u) but invisible to a normal listing.
pkg_state() {
    if sh_ pm list packages "$1" | grep -qx "package:$1"; then echo visible
    elif sh_ pm list packages -u "$1" | grep -qx "package:$1"; then echo hidden
    else echo absent; fi
}

status() {
    echo "home:          $(home)"
    echo "wolf:          $(pkg_state $WOLF_PKG)"
    echo "home starter:  $(pkg_state com.amazon.firehomestarter)"
    echo "OTA updater:   $(pkg_state com.amazon.device.software.ota)"
}

case "${1:-}" in
    status) status ;;
    install)
        [ -f "${2:-}" ] || die "usage: $0 install <path-to-wolf.apk>"
        adb -s "$D" install -r "$2" ;;
    set)
        sh_ pm list packages $WOLF_PKG | grep -q . || die "Wolf is not installed (use: $0 install <wolf.apk>)"
        sh_ cmd package set-home-activity "$WOLF"
        sh_ input keyevent KEYCODE_HOME
        sleep 2; status
        [ "$(home)" = "$WOLF" ] || echo "HOME still resolves elsewhere: hide the home starter once with root (boot-actions.example.sh)" ;;
    unstick)
        for _ in 1 2 3 4 5 6 7 8 9 10; do
            sh_ am force-stop $WOLF_PKG
            sh_ input keyevent KEYCODE_HOME
            sleep 0.5
        done
        status ;;
    undo)
        sh_ cmd package set-home-activity "$STOCK" || echo "the stock launcher is disabled: re-enable it with root first (see firetv/README.md, Undo)"
        sh_ input keyevent KEYCODE_HOME
        status ;;
    *) sed -n '2,17p' "$0" | sed 's/^# \{0,1\}//'; exit 1 ;;
esac
