#!/bin/sh
# 90-rollback.sh -- undo the kit, in reverse order. Nothing is deleted from
# the rootfs; mounts are dropped and the files we backed up are restored.
#
#   sh 90-rollback.sh                  # show what would be undone
#   sh 90-rollback.sh --apply          # undo it
#   sh 90-rollback.sh --apply --keep-updates   # keep firmware updates blocked
#   sh 90-rollback.sh --apply --purge          # also delete /var/lib/lg-{lockout,speed}
#
# A reboot clears any bind mount that survives, and a factory reset removes
# root + Homebrew Channel + every change the kit made (but also all your apps).
set -u
KIT_DIR=$(CDPATH='' cd -- "$(dirname -- "$0")" 2>/dev/null && pwd)
. "$KIT_DIR/common.sh" || exit 1

LOCK_DEST=${LOCK_DEST:-/var/lib/lg-lockout}
SPEED_DEST=${SPEED_DEST:-/var/lib/lg-speed}
HOOKS="/var/lib/webosbrew/init.d/10-lg-lockout /var/lib/webosbrew/init.d/50-lg-speed"
SPOOLS="/tmp/rdxd /tmp/uploadd /var/spool/rdxd /var/spool/uploadd /var/spool/uploadd/pending /var/spool/uploadd/uploaded"
APP_LIST_DIR=/var/preferences/com.webos.applicationManager/blockedSystemAppList
PRELOAD_CONF=/var/preferences/webos-preload-manager-conf.json
PRELOAD_SVC=luna://com.webos.service.preloadmanager

# fixture mode: keep every path inside the fake tree
if [ -n "$ROOT" ]; then
    LOCK_DEST="$ROOT$LOCK_DEST"; SPEED_DEST="$ROOT$SPEED_DEST"
    APP_LIST_DIR="$ROOT$APP_LIST_DIR"; PRELOAD_CONF="$ROOT$PRELOAD_CONF"
    _h=""
    for h in $HOOKS; do _h="$_h $ROOT$h"; done
    HOOKS=$_h
fi
DEST=$LOCK_DEST   # backup_once() destination

APPLY=0; KEEP_UPDATES=0; PURGE=0
while [ $# -gt 0 ]; do
    case $1 in
        --apply)        APPLY=1 ;;
        --keep-updates) KEEP_UPDATES=1 ;;
        --purge)        PURGE=1 ;;
        -h|--help)      sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *)              die "unknown option: $1" ;;
    esac
    shift
done
[ "$APPLY" = 1 ] && DRY_RUN=0

step() { printf '\n== %s\n' "$*"; }
unmount_path() { # <mountpoint>
    _p=$1
    [ -n "$(mounted_source "$_p")" ] || return 0
    if [ -n "$ROOT" ]; then log "test mode: would umount $_p"; return 0; fi
    umount "$_p" 2>/dev/null || umount -l "$_p" 2>/dev/null \
        || { warn "could not unmount $_p (a reboot will clear it)"; return 1; }
    log "unmounted $_p"
}

step "unmount lockout"
# hosts bind mount
if grep -q "lg-tv lockout: begin" /etc/hosts 2>/dev/null; then
    unmount_path /etc/hosts
fi
for p in $SPOOLS; do unmount_path "$p"; done
# neutered daemons
if [ -r /proc/mounts ]; then
    while read -r src mp rest; do
        [ "$src" = "$LOCK_DEST/empty" ] && unmount_path "$mp"
    done < /proc/mounts
fi

step "remove boot hooks"
for h in $HOOKS; do
    if [ -e "$h" ]; then act rm -f "$h" && log "removed $h"; else log "absent: $h"; fi
done

if [ "$KEEP_UPDATES" = 0 ]; then
    step "re-enable firmware updates"
    _f=$(rpath /var/luna/preferences/webosbrew_block_updates)
    if [ -e "$_f" ]; then act rm -f "$_f" && log "removed block_updates flag"; fi
else
    step "keeping firmware updates blocked (--keep-updates)"
fi

step "restore settings"
for st in "$LOCK_DEST/state/applied" "$SPEED_DEST/state/applied"; do
    [ -r "$st" ] || continue
    while read -r kind a b c; do
        [ "$kind" = setting ] || continue
        # state records "setting <cat> <key> <original-value>"
        if [ -z "${c:-}" ]; then warn "  incomplete state line: $kind $a $b"; continue; fi
        if [ "$DRY_RUN" = 1 ]; then log "  DRY: $a/$b -> $c"; continue; fi
        if set_setting "$a" "$b" "$c"; then log "  $a/$b -> $c"; else warn "  could not restore $a/$b"; fi
    done < "$st"
done

step "un-hide apps"
for st in "$LOCK_DEST/state/applied" "$SPEED_DEST/state/applied"; do
    [ -r "$st" ] || continue
    ids=$(awk '$1=="hidden" {print $2}' "$st" | tr '\n' ' ')
    [ -n "$ids" ] || continue
    listf=$(ls -1 "$APP_LIST_DIR"/*.json 2>/dev/null | head -n 1)
    [ -n "${listf:-}" ] || { warn "no blocked-app list to edit"; continue; }
    if [ "$DRY_RUN" = 1 ]; then log "  DRY: unhide $ids"; continue; fi
    backup_once "${listf#$ROOT}" || true
    tmp="$listf.tmp.$$"
    ids_from_list "$listf" > "$tmp.ids"
    : > "$tmp.body"
    while read -r id; do
        case " $ids " in *" $id "*) continue ;; esac
        if [ -s "$tmp.body" ]; then printf ',"%s"' "$id" >> "$tmp.body"; else printf '"%s"' "$id" >> "$tmp.body"; fi
    done < "$tmp.ids"
    printf '{"blocked_system_applist":[%s]}\n' "$(cat "$tmp.body")" > "$tmp" \
        && mv -f "$tmp" "$listf" && log "  unhid: $ids"
    rm -f "$tmp.ids" "$tmp.body"
done

step "re-enable preloads"
if have luna-send && [ "$DRY_RUN" = 0 ]; then
    for st in "$LOCK_DEST/state/applied" "$SPEED_DEST/state/applied"; do
        [ -r "$st" ] || continue
        for id in $(awk '$1=="preload" {print $2}' "$st"); do
            luna "$PRELOAD_SVC/setPreloadPolicy" \
                "{\"application\":{\"id\":\"$id\",\"isEnabled\":true}}" >/dev/null 2>&1 \
                && log "  preload on: $id" || warn "  could not re-enable $id"
        done
    done
fi

step "restore consent files"
for b in "$LOCK_DEST"/backup/*.orig "$SPEED_DEST"/backup/*.orig; do
    [ -e "$b" ] || continue
    name=$(basename "$b" .orig)
    target=$(printf '%s' "$name" | sed 's|_|/|g')   # _var_luna_x -> /var/luna/x
    [ -f "$(rpath "$target")" ] || continue
    if [ "$DRY_RUN" = 1 ]; then log "  DRY: restore $target"; continue; fi
    cp -p "$b" "$(rpath "$target")" && log "  restored $target"
done

if [ "$PURGE" = 1 ]; then
    step "purge kit state"
    act rm -rf "$LOCK_DEST" "$SPEED_DEST"
    log "removed $LOCK_DEST $SPEED_DEST"
fi

printf '\n'
if [ "$DRY_RUN" = 1 ]; then
    log "plan complete -- nothing changed. Re-run with --apply."
else
    log "rollback done. Reboot to be certain: sync; reboot"
    log "Note: network-level blocks (router/DNS) are untouched by this script."
fi
