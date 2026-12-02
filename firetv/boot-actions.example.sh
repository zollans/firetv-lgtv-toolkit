#!/system/bin/sh
# boot-actions.example.sh -- what to run ONCE as uid 0 on the Fire TV.
#
# auto-root.sh runs $REMOTE_DIR/boot-actions.sh as root after its exploit succeeds. Push this
# file there to make Wolf Launcher the permanent home and stop Amazon's OTA updater:
#
#   adb -s <fire-tv-ip>:5555 push boot-actions.example.sh /data/local/tmp/mantis/boot-actions.sh
#   ADB_SERIAL=<fire-tv-ip>:5555 ./auto-root.sh oneshot      # right after a reboot
#
# Package state persists across reboots, so after one PASS you can put the no-op default back.
# Undo (as root): pm enable the launcher component and pm unhide the four packages below.
echo "[journal] boot-actions start uid=$(id -u)"
ok=1
pm disable com.amazon.tv.launcher/.ui.HomeActivity_vNext || ok=0   # stock launcher's HOME activity
pm hide --user 0 com.amazon.firehomestarter || ok=0                # grabs HOME back for Amazon
pm hide --user 0 com.amazon.device.software.ota || ok=0            # OTA updater
pm hide --user 0 com.amazon.device.software.ota.override || ok=0
pm hide --user 0 com.amazon.tv.forcedotaupdater.v2 || ok=0
cmd package set-home-activity com.wolf.firelauncher/.screens.launcher.LauncherActivity || ok=0
[ "$ok" = 1 ] && echo "ROOT_ACTIONS=PASS" || echo "ROOT_ACTIONS=FAIL"
