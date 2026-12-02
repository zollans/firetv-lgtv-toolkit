#!/bin/sh
# 10-lockdown.sh -- cut LG telemetry, ads/ACR consent and OTA updates on a
# rooted webOS TV. Reversible; nothing on the read-only rootfs is modified.
#
#   sh 10-lockdown.sh              # plan only (default)
#   sh 10-lockdown.sh --apply      # do it
#
# What it does, in order:
#   1. snapshots pristine /etc/hosts once
#   2. builds a hosts file with the telemetry + OTA domains blackholed
#   3. bind-mounts it over /etc/hosts (hosts lives on a RO overlay, so this is
#      the only way to change it -- same technique Homebrew Channel uses)
#   4. enables Homebrew Channel's own update blocker
#      (/var/luna/preferences/webosbrew_block_updates)
#   5. read-only tmpfs over uploadd/rdxd spool dirs so crash data cannot be
#      written even before DNS fails
#   6. switches off ACR (Live Plus) and home promotions via settingsservice
#   7. installs an init.d hook so all of the above comes back after a reboot
#
# Flags:
#   --apply            actually change things
#   --no-ota           telemetry only, leave firmware updates alone
#   --kill-daemons     ALSO bind empty files over uploadd/rdxd/admanager/acr2
#                      (stronger, but a respawn loop would cost CPU -- check
#                      `ps` for churn afterwards)
#   --decline-consent  ALSO flip the consent flags in /var/luna/preferences
#                      (eula/option/general). Medium confidence: shapes vary by
#                      webOS version. Backed up; opt-in for that reason.
#   --no-hook          don't install the boot hook
#   --boot             internal: quiet re-apply used by the boot hook
set -u
KIT_DIR=$(CDPATH='' cd -- "$(dirname -- "$0")" 2>/dev/null && pwd)
. "$KIT_DIR/common.sh" || exit 1

DEST=${DEST:-/var/lib/lg-lockout}
HBC_INITD=/var/lib/webosbrew/init.d
[ -n "$ROOT" ] && { DEST="$ROOT$DEST"; HBC_INITD="$ROOT$HBC_INITD"; }
HOOK=$HBC_INITD/10-lg-lockout
STATE=$DEST/state/applied

APPLY=0; WITH_OTA=1; KILL_DAEMONS=0; DECLINE_CONSENT=0; NO_HOOK=0; BOOT=0

while [ $# -gt 0 ]; do
    case $1 in
        --apply)           APPLY=1 ;;
        --no-ota)          WITH_OTA=0 ;;
        --kill-daemons)    KILL_DAEMONS=1 ;;
        --decline-consent) DECLINE_CONSENT=1 ;;
        --no-hook)         NO_HOOK=1 ;;
        --boot)            BOOT=1; APPLY=1; NO_HOOK=1 ;;
        -h|--help)         sed -n '2,30p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *)                 die "unknown option: $1" ;;
    esac
    shift
done
[ "$APPLY" = 1 ] && DRY_RUN=0

# --- domain lists (kept inline so this is a single file you can paste) ------
TELEMETRY_DOMAINS='
nextlgsdp.com
ibs.nextlgsdp.com
ibsstat.nextlgsdp.com
rdx2.nextlgsdp.com
ae.nextlgsdp.com
au.nextlgsdp.com
ca.nextlgsdp.com
de.nextlgsdp.com
ae.rdx2.nextlgsdp.com
au.rdx2.nextlgsdp.com
de.ibs.nextlgsdp.com
cdpbeacon.lgtvcommon.com
cdplauncher.lgtvcommon.com
cdpsvc.lgtvcommon.com
cpauth.lgtvcommon.com
recommend.lgtvcommon.com
homeprv.lgtvcommon.com
nudge.lgtvcommon.com
service.lgtvcommon.com
ads.lgtvcommon.com
aic.ads.lgtvcommon.com
lgchhomeapp.lgtvcommon.com
wiseconfig.lgtvcommon.com
netflixvoice.lgtvcommon.com
pnv.lgtvcommon.com
qcardservice.lgtvcommon.com
wiseresource.lgtvcommon.com
rdl.lgtvcommon.com
info.lgsmartad.com
lgsmartad.com
ad.lgappstv.com
adsdtvc.com
smart.adtvc.app
alphonso.tv
ueiwsp.com
www.ueiwsp.com
ngfts.lge.com
kic-ngfts.lge.com
eic-ngfts.lge.com
aic-ngfts.lge.com
qt2-ngfts.lge.com
kic-gfts.lge.com
eic-gfts.lge.com
aic-gfts.lge.com
gfts.lge.com
initscr.lge.com
lggalleryplus.com
lgechannel.com
bss.lgechannel.com
lgunifiedsmart.com
fms.lgunifiedsmart.com
tv.wiselg.com
lgshopsvc.lgappstv.com
am.lge.com
lgtvonline.lge.com
'
OTA_DOMAINS='
snu.lge.com
su.lge.com
su-ssl.lge.com
snu-dev.lge.com
su-dev.lge.com
nsu.lge.com
'

# Spool dirs where uploadd/rdxd stage crash + analytics data.
SPOOLS="
/tmp/rdxd
/tmp/uploadd
/var/spool/rdxd
/var/spool/uploadd
/var/spool/uploadd/pending
/var/spool/uploadd/uploaded
"
# Optional daemons to neuter (--kill-daemons). sdx/faultmanager deliberately
# left alone: sdx is DNS-blocked and faultmanager is part of some boot paths.
DAEMONS="uploadd rdxd admanager acr2 care365 remotelogger update"

# Settings to flip via luna. Verified key names (Homebrew Channel ecosystem).
ACR_SETTINGS="
option:livePlus
option:livePromotion
general:homePromotion
"

# ---------------------------------------------------------------------------
note() { # append to the rollback state file (state dir is created lazily)
    [ "$DRY_RUN" = "1" ] && return 0
    mkdir -p "$(dirname "$STATE")" 2>/dev/null || return 0
    printf '%s\n' "$*" >> "$STATE" 2>/dev/null || true
}
step() { printf '\n== %s\n' "$*"; }

# ---------------------------------------------------------------------------
build_hosts() {
    _domains=$TELEMETRY_DOMAINS
    [ "$WITH_OTA" = 1 ] && _domains="$_domains $OTA_DOMAINS"
    if [ "$DRY_RUN" = "1" ]; then
        _n=$(printf '%s\n' $_domains | grep -c '^[a-z]')
        log "DRY: would build $DEST/hosts.block ($_n names, hosts + IPv6 family)"
        return 0
    fi
    mkdir -p "$DEST" 2>/dev/null || die "cannot create $DEST"
    if [ ! -f "$DEST/hosts.orig" ]; then
        cp "$(rpath /etc/hosts)" "$DEST/hosts.orig" 2>/dev/null \
            || die "cannot snapshot /etc/hosts"
        log "snapshot /etc/hosts -> $DEST/hosts.orig"
    fi
    _tmp=$DEST/hosts.block.tmp.$$
    {
        cat "$DEST/hosts.orig"
        printf '\n# === lg-tv lockout: begin (regenerated every boot) ===\n'
        for d in $_domains; do
            printf '0.0.0.0 %s\n::1 %s\n' "$d" "$d"
        done
        printf '# === lg-tv lockout: end ===\n'
    } > "$_tmp" 2>/dev/null || die "cannot write $_tmp"
    cat "$_tmp" > "$DEST/hosts.block" || die "cannot write $DEST/hosts.block"
    rm -f "$_tmp"
    log "built $DEST/hosts.block: $(grep -c '^0\.0\.0\.0 ' "$DEST/hosts.block") blocked names"
}

apply_hosts_mount() {
    if [ -n "$ROOT" ]; then log "test mode: would bind-mount hosts"; return 0; fi
    [ -r /proc/mounts ] || { warn "/proc/mounts unreadable"; return 1; }
    # On this kernel /proc/mounts reports the backing block device as the
    # source for file bind-mounts, so match our marker line instead.
    if grep -q "lg-tv lockout: begin" /etc/hosts 2>/dev/null; then
        log "hosts block already active (content refreshed)"
        return 0
    fi
    act mount --bind "$DEST/hosts.block" /etc/hosts || {
        warn "bind mount over /etc/hosts failed"; return 1; }
    log "bound $DEST/hosts.block over /etc/hosts"
}

# Make a file or directory unusable by mounting an empty tmpfs over it.
block_path() {
    _p=$1
    if [ -n "$ROOT" ]; then log "test mode: would block $_p"; return 0; fi
    [ -e "$_p" ] || return 0
    [ "$(mounted_source "$_p")" = tmpfs ] && return 0
    mount -t tmpfs -o size=16k,mode=0555 tmpfs "$_p" 2>/dev/null \
        || mount -t tmpfs tmpfs "$_p" 2>/dev/null \
        || { warn "could not block $_p"; return 1; }
    log "blocked: $_p"
}

neuter_binary() { # <path>
    _p=$1
    if [ -n "$ROOT" ]; then log "test mode: would neuter $_p"; return 0; fi
    [ -e "$_p" ] || return 0
    # Skip anything already mounted over. /proc/mounts lists a file bind by its
    # block device, never by $DEST/empty, so comparing sources never matched and
    # every run stacked another bind. Those binds propagate into the app jails,
    # and two runs left ~4500 extra mounts with systemd pegged at 100% CPU.
    if awk -v mp="$_p" '$5 == mp { f = 1 } END { exit !f }' /proc/self/mountinfo 2>/dev/null; then
        return 0
    fi
    mount --bind "$DEST/empty" "$_p" 2>/dev/null || { warn "could not neuter $_p"; return 1; }
    log "neutered: $_p"
}

set_setting_soft() { # category key value
    _cur=$(get_setting "$1" "$2" 2>/dev/null)
    if [ -z "$_cur" ]; then
        log "  skip $1/$2 (key not on this firmware)"
        return 0
    fi
    if [ "$_cur" = "$3" ]; then
        log "  $1/$2 already $3"
        return 0
    fi
    if [ "$DRY_RUN" = "1" ]; then
        log "  DRY: $1/$2: $_cur -> $3"
        return 0
    fi
    if set_setting "$1" "$2" "$3"; then
        log "  $1/$2: $_cur -> $3"
        note "setting $1 $2 $_cur"
    else
        warn "  $1/$2 could not be set (firmware may use a different key)"
    fi
}

# Flip `"key":"on"`/`"key":true` in a JSON prefs file, with a backup.
decline_kv() { # <file> <key> <off-or-false>
    _f=$(rpath "$1")
    [ -f "$_f" ] || { log "  skip $1 (absent)"; return 0; }
    if [ "$DRY_RUN" = "1" ]; then
        log "  DRY: decline $1 key $2"; return 0
    fi
    backup_once "$1" || return 1
    _expr="s/\(\"$2\"[[:space:]]*:[[:space:]]*\)\"on\"/\1\"$3\"/g; s/\(\"$2\"[[:space:]]*:[[:space:]]*\)\"true\"/\1\"$3\"/g; s/\(\"$2\"[[:space:]]*:[[:space:]]*\)true/\1$3/g"
    sed_replace "$_expr" "$_f" || { warn "  rewrite failed on $1"; return 1; }
    note "consent $1 $2"
}

# ---------------------------------------------------------------------------
step "preconditions"
require_root
if [ -n "$ROOT" ]; then
    log "fixture mode: ROOT=$ROOT (no mounts, no luna)"
else
    [ -d "$HBC_INITD" ] || die "missing $HBC_INITD -- is Homebrew Channel installed and rooted?"
    have luna-send || warn "no luna-send: settings changes will be skipped"
fi

step "hosts blocklist"
build_hosts
apply_hosts_mount

step "homebrew channel update blocker"
if [ -n "$ROOT" ]; then
    log "test mode: would create /var/luna/preferences/webosbrew_block_updates"
else
    act touch "$(rpath /var/luna/preferences/webosbrew_block_updates)"
    log "enabled HBC block_updates flag"
    note "hbc block_updates"
fi

step "telemetry spool lockout"
for s in $SPOOLS; do
    p=$(rpath "$s")
    [ -n "$ROOT" ] || [ -d "$p" ] || mkdir -p "$p" 2>/dev/null
    block_path "$p"
done

if [ "$KILL_DAEMONS" = 1 ]; then
    step "neuter telemetry daemons"
    mkdir -p "$DEST" 2>/dev/null
    [ -n "$ROOT" ] || : > "$DEST/empty"
    for d in $DAEMONS; do
        neuter_binary "/usr/sbin/$d"
        neuter_binary "/usr/bin/$d"
    done
    # Masking only stops a respawn; at boot the daemons are usually already
    # running, so stop the live processes too.
    if [ -z "$ROOT" ] && [ "$DRY_RUN" = 0 ]; then
        for d in $DAEMONS; do
            killall "$d" 2>/dev/null && log "  stopped running $d"
        done
        # acr2 ignores SIGTERM
        sleep 1
        for d in $DAEMONS; do
            pidof "$d" >/dev/null 2>&1 && killall -9 "$d" 2>/dev/null && log "  force-stopped $d"
        done
    fi
fi

step "ACR / promotion settings"
for ck in $ACR_SETTINGS; do
    set_setting_soft "${ck%%:*}" "${ck#*:}" off
done

if [ "$WITH_OTA" = 1 ]; then
    step "software update master switch"
    # /usr/sbin/update raises "a new version is available" even with Auto
    # Update off ("NSU Update Version is found(AutomaticUpdate:false) - create
    # Update popup"). It checks ~57 s after power-on, before this hook runs
    # (~63 s), so the hosts block and daemon mask are too late for that first
    # check. softwareUpdateEnable lives in the settings DB, so false is already
    # in effect when the updater starts at the next boot.
    set_setting_soft support softwareUpdateEnable false
    # Tested 2026-12-01: the switch alone is not enough. The updater still
    # raised its alert 55 s after power-on (it stays up 2 minutes), because
    # Homebrew Channel's startup only begins at ~51 s and no hook can beat the
    # check. Closing it from here does not work either: notificationmgr refuses
    # closeAllAlerts from this context, and SAM refuses closing the alert app.
    # What does stop it: Quick Start+ (no full boot on power-on), declining
    # LG's general terms (the updater skips its auto check), or a router DNS
    # block of the update hosts.
fi

if [ "$DECLINE_CONSENT" = 1 ]; then
    step "decline consent flags (opt-in, medium confidence)"
    decline_kv /var/luna/preferences/option voiceAllowed false
    decline_kv /var/luna/preferences/option voice2Allowed false
    decline_kv /var/luna/preferences/option usageCare false
    decline_kv /var/luna/preferences/option dbgLogUpload false
    decline_kv /var/luna/preferences/option faultLogUpload false
    decline_kv /var/luna/preferences/option watchedListCollection off
    decline_kv /var/luna/preferences/option thirdPartyCookie off
    decline_kv /var/luna/preferences/general aiNudge off
    decline_kv /var/luna/preferences/general screenSaverAd off
    decline_kv /var/luna/preferences/general homePromotion off
    decline_kv /var/luna/preferences/general launchEulaByHome false
    # blanket ACR/privacy consent refusal (scoped to the eula file only)
    _eula=$(rpath /var/luna/preferences/eula)
    if [ -f "$_eula" ] && [ "$DRY_RUN" = "0" ]; then
        backup_once /var/luna/preferences/eula || true
        sed_replace 's/\("allowed"[[:space:]]*:[[:space:]]*\)true/\1false/g; s/\("accepted"[[:space:]]*:[[:space:]]*\)true/\1false/g' "$_eula" \
            && log "  declined allowed/accepted flags in eula" \
            || warn "  eula rewrite failed (restore from $DEST/backup)"
        note "consent eula blanket"
        mkdir -p "$(rpath /mnt/lg/cmn_data/acr/data)" 2>/dev/null
        : > "$(rpath /mnt/lg/cmn_data/acr/data/eula_disallowed_rebooted)" 2>/dev/null \
            && log "  ACR opt-out marker written"
    elif [ "$DRY_RUN" = "1" ]; then
        log "  DRY: would decline eula allowed/accepted flags + write ACR marker"
    fi
fi

if [ "$NO_HOOK" = 0 ]; then
    step "boot persistence"
    if [ "$DRY_RUN" = "1" ]; then
        log "DRY: would install $HOOK and $DEST/lg-lockout.sh"
    else
        mkdir -p "$HBC_INITD" "$DEST" 2>/dev/null || die "cannot create hook dirs"
        cp "$0" "$DEST/lg-lockout.sh" 2>/dev/null || die "cannot copy script to $DEST"
        # the copied script sources common.sh from its own directory
        cp "$KIT_DIR/common.sh" "$DEST/common.sh" 2>/dev/null || die "cannot copy common.sh to $DEST"
        chmod 0755 "$DEST/lg-lockout.sh"
        # re-apply at boot with the same options this run was given
        BOOT_FLAGS=
        [ "$WITH_OTA" = 0 ] && BOOT_FLAGS="$BOOT_FLAGS --no-ota"
        [ "$KILL_DAEMONS" = 1 ] && BOOT_FLAGS="$BOOT_FLAGS --kill-daemons"
        cat > "$HOOK" <<EOF
#!/bin/sh
# lg-tv lockout: re-assert hosts block + spool mounts every boot.
# Installed by 10-lockdown.sh. Remove with 90-rollback.sh.
sleep 3
[ -x "$DEST/lg-lockout.sh" ] && "$DEST/lg-lockout.sh" --boot$BOOT_FLAGS >>"$DEST/boot.log" 2>&1
exit 0
EOF
        chmod 0755 "$HOOK" || die "cannot chmod $HOOK"
        log "installed $HOOK"
        note "hook $HOOK"
        # keep the log bounded
        if [ -f "$DEST/boot.log" ] && [ "$(wc -c < "$DEST/boot.log" | tr -d ' ')" -gt 65536 ]; then
            tail -n 200 "$DEST/boot.log" > "$DEST/boot.log.tmp" && mv -f "$DEST/boot.log.tmp" "$DEST/boot.log"
        fi
    fi
fi

printf '\n'
if [ "$DRY_RUN" = "1" ]; then
    log "plan complete -- nothing changed. Re-run with --apply."
else
    log "applied. Verify with: sh 30-verify.sh"
    log "Roll back with:      sh 90-rollback.sh --apply"
fi
