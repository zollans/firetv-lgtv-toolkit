#!/usr/bin/env bash
# Fire TV (AFTMM "mantis", Fire OS 6.7.1.1 / NS6711) temporary-root automator.
#
# The exploit itself is NOT part of this repo. Stage your own build of it on the
# TV first: $REMOTE_DIR/ghostlock_root and $REMOTE_DIR/mantis.conf (see firetv/README.md).
#
# Root on this build is a kernel exploit (CVE-2026-43499): it is temporary, it
# runs ONE staged script as uid 0, and it allows ONE attempt per boot. Nothing
# survives a reboot, so this watcher re-runs the exploit whenever the TV boots.
#
# It must run from a host that can reach the TV over ADB (the Mac). There is no
# on-device equivalent: without an unlocked bootloader nothing can re-execute the
# exploit after boot.
#
# Usage:
#   ADB_SERIAL=<fire-tv-ip>:5555 ./auto-root.sh status
#
#   ./auto-root.sh status          show last known state
#   ./auto-root.sh oneshot         attempt once if this boot is not done yet
#   ./auto-root.sh oneshot --force attempt even if the TV has been up a while
#   ./auto-root.sh watch           stay resident, root after every reboot
#   ./auto-root.sh install         install/refresh the launchd agent (watch mode)
#   ./auto-root.sh uninstall       remove the launchd agent
#
set -u

CONF="$HOME/Library/Application Support/firetv-autoroot/config"
[ -z "${ADB_SERIAL:-}" ] && [ -f "$CONF" ] && . "$CONF"   # written by install
SERIAL="${ADB_SERIAL:?set ADB_SERIAL=<fire-tv-ip>:5555 (Developer options > ADB debugging on the TV)}"
REMOTE="${REMOTE_DIR:-/data/local/tmp/mantis}"
BOOT_SCRIPT="${BOOT_SCRIPT:-boot-actions.sh}"
POLL="${POLL:-20}"
MAX_UPTIME="${MAX_UPTIME:-600}"          # seconds after boot that the exploit still tends to work
STATE_DIR="$HOME/Library/Application Support/firetv-autoroot"
STATE_FILE="$STATE_DIR/state"
LOG_FILE="$HOME/Library/Logs/firetv-autoroot.log"
LABEL="${AGENT_LABEL:-local.firetv-autoroot}"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"

mkdir -p "$STATE_DIR" "$(dirname "$LOG_FILE")"

log() {
    printf '%s  %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" >> "$LOG_FILE"
    [ -t 1 ] && printf '%s\n' "$*" >&2
    return 0
}

adb_c() { adb -s "$SERIAL" "$@"; }

connected() {
    adb connect "$SERIAL" >/dev/null 2>&1
    [ "$(adb devices | awk -v d="$SERIAL" '$1==d{print $2}')" = "device" ]
}

boot_id() { adb_c shell 'cat /proc/sys/kernel/random/boot_id 2>/dev/null' 2>/dev/null | tr -d '\r'; }
uptime_s() { adb_c shell 'cut -d. -f1 /proc/uptime' 2>/dev/null | tr -d '\r'; }
booted()   { [ "$(adb_c shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = "1" ]; }

state_get() { [ -f "$STATE_FILE" ] && cat "$STATE_FILE" 2>/dev/null; }
state_put() { printf '%s\n' "$*" > "$STATE_FILE"; }

stage_boot_script() {
    if ! adb_c shell "[ -f $REMOTE/$BOOT_SCRIPT ]" 2>/dev/null; then
        cat > /tmp/firetv-boot-actions.sh <<'EOF'
#!/system/bin/sh
# Runs as uid 0 right after the exploit succeeds. Add root commands here.
# The launcher/OTA changes already persist across reboots, so this is a no-op
# unless you add something (e.g. refreshing a package state).
echo "[journal] boot-actions start uid=$(id -u)"
echo "ROOT_ACTIONS=PASS"
EOF
        adb_c push /tmp/firetv-boot-actions.sh "$REMOTE/$BOOT_SCRIPT" >/dev/null 2>&1
        adb_c shell chmod 755 "$REMOTE/$BOOT_SCRIPT"
        log "staged $REMOTE/$BOOT_SCRIPT"
    fi
}

attempt() {
    local bid; bid="$(boot_id)"
    [ -n "$bid" ] || { log "cannot read boot_id; device unreachable"; return 2; }

    local prev; prev="$(state_get)"
    case "$prev" in
        "$bid "*)
            log "boot ${bid%%-*} already attempted ($prev); waiting for next boot"
            return 3 ;;
    esac

    local up; up="$(uptime_s)"; up="${up:-99999}"
    if [ "$up" -gt "$MAX_UPTIME" ] && [ "${FORCE:-0}" != "1" ]; then
        log "uptime ${up}s > ${MAX_UPTIME}s: exploit needs a fresh boot, skipping this boot"
        state_put "$bid skipped-uptime $(date +%s)"
        return 3
    fi

    stage_boot_script
    log "attempting root on boot ${bid%%-*} (uptime ${up}s)"

    adb_c shell "rm -f $REMOTE/root.log" >/dev/null 2>&1
    adb_c shell "cd $REMOTE && nohup ./ghostlock_root --profile ./mantis.conf --tries 1 --exec ./$BOOT_SCRIPT > root.log 2>&1 </dev/null &" >/dev/null 2>&1 &
    local deadline=$(( $(date +%s) + 240 )) log_text
    while [ "$(date +%s)" -lt "$deadline" ]; do
        sleep 5
        log_text="$(adb_c shell "cat $REMOTE/root.log 2>/dev/null" 2>/dev/null | tr -d '\r')"
        case "$log_text" in
            *"ROOT_ACTIONS=PASS"*)  state_put "$bid pass $(date +%s)"; log "ROOT PASS (boot ${bid%%-*})"; return 0 ;;
            *"ROOT_ACTIONS=FAIL"*)  state_put "$bid fail-script $(date +%s)"; log "root script failed (boot ${bid%%-*})"; return 1 ;;
            *"holding reclaim"*)    state_put "$bid fail-exploit $(date +%s)"; log "exploit failed, needs reboot (boot ${bid%%-*})"; return 1 ;;
        esac
    done
    state_put "$bid timeout $(date +%s)"
    log "exploit timed out (boot ${bid%%-*})"
    return 1
}

watch() {
    log "watch started (device $SERIAL, poll ${POLL}s)"
    local last_boot="" last_try=""
    while :; do
        if connected && booted; then
            local bid; bid="$(boot_id)"
            if [ -n "$bid" ] && [ "$bid" != "$last_boot" ]; then
                last_boot="$bid"
                # give the TV a moment to settle, then make our one attempt
                sleep 8
                attempt || true
            fi
        fi
        sleep "$POLL"
    done
}

status() {
    if ! connected; then echo "device: offline ($SERIAL)"; return 1; fi
    echo "device: $SERIAL online"
    echo "boot:   $(boot_id)  uptime=$(uptime_s)s"
    echo "home:   $(adb_c shell 'cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME' 2>/dev/null | tail -1 | tr -d '\r')"
    echo "state:  $(state_get)"
    echo "log:    $LOG_FILE"
}

agent_installed() { [ -f "$PLIST" ]; }

install_agent() {
    mkdir -p "$(dirname "$PLIST")" "$STATE_DIR"
    # launchd cannot execute from ~/Documents on recent macOS (TCC), so keep a copy here.
    cp -f "$(cd "$(dirname "$0")" && pwd)/auto-root.sh" "$STATE_DIR/auto-root.sh"
    chmod +x "$STATE_DIR/auto-root.sh"
    printf 'ADB_SERIAL=%s\n' "$SERIAL" > "$CONF"
    cat > "$PLIST" <<PLIST_EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>${LABEL}</string>
  <key>ProgramArguments</key>
  <array>
    <string>/bin/bash</string>
    <string>${STATE_DIR}/auto-root.sh</string>
    <string>watch</string>
  </array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>StandardOutPath</key><string>${LOG_FILE}</string>
  <key>StandardErrorPath</key><string>${LOG_FILE}</string>
  <key>EnvironmentVariables</key>
  <dict><key>PATH</key><string>/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin</string></dict>
</dict>
</plist>
PLIST_EOF
    launchctl bootout "gui/$(id -u)/$LABEL" >/dev/null 2>&1
    launchctl bootstrap "gui/$(id -u)" "$PLIST" 2>&1 || launchctl load -w "$PLIST"
    log "launchd agent installed: $PLIST"
}

uninstall_agent() {
    launchctl bootout "gui/$(id -u)/$LABEL" >/dev/null 2>&1
    rm -f "$PLIST"
    log "launchd agent removed"
}

case "${1:-}" in
    status) status ;;
    oneshot) shift || true; [ "${1:-}" = "--force" ] && FORCE=1; attempt ;;
    watch) watch ;;
    install) install_agent ;;
    uninstall) uninstall_agent ;;
    *) sed -n '2,30p' "$0" | sed 's/^# \{0,1\}//'; exit 1 ;;
esac
