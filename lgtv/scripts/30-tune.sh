#!/bin/sh
# 30-tune.sh -- runtime tunings for a rooted webOS TV.
#
# STATUS: deliberately minimal. Everything aggressive was measured and REJECTED
# on 50UR8000AUA / webOS 10.3.1 (4x 1.0 GHz, single OPP, 1.2 GB RAM).
#
#   sh 30-tune.sh            # plan
#   sh 30-tune.sh --apply    # apply (only noatime today)
#
# ---------------------------------------------------------------------------
# MEASUREMENTS — what happened when each was tried (CPU PSI = real contention)
#
#   stock                                   cpu PSI 3.5-5%   browser ~1.9s
#   chrt -f 20 on surface-manager+flutter   cpu PSI 33%      browser 3.1s   REJECTED
#   zram 384M + swappiness 10 + readahead   cpu PSI 33%      browser 3.2s   REJECTED
#   zram 384M + vfs_cache_pressure 50 +
#     page-cluster 0 + read_ahead 1024      cpu PSI 33%      home 2.5s      REJECTED
#   reverted to stock                       cpu PSI 5%       baseline back
#
# Lessons:
#   * Real-time priority on the compositor starves the whole box. Never again.
#   * zram on 4x 1.0 GHz costs more in lzo-rle compression than the flash swap
#     it replaces; the TV was not IO-bound (io PSI ~0), so there was nothing to
#     win. Keep the factory f2io swap.
#   * read_ahead 1024 on a small eMMC is counterproductive.
#   * The box is NOT CPU/IO/memory bound at idle (PSI all < 5%). Its menu cost
#     is per-app init on a 1 GHz core, plus compositing over a live HDMI plane.
#     That is a "do less work" problem, not a "tune the kernel" problem.
# ---------------------------------------------------------------------------
set -u
KIT_DIR=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
. "$KIT_DIR/common.sh" || exit 1

APPLY=0
case ${1:-} in
    --apply)   APPLY=1; DRY_RUN=0 ;;
    -h|--help) sed -n '2,34p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    "")        DRY_RUN=1 ;;
    *)         die "unknown option: $1" ;;
esac

step() { printf '\n== %s\n' "$*"; }

step "mount options (the only surviving tuning)"
for m in /var /media; do
    if [ "$DRY_RUN" = 1 ]; then
        log "DRY: remount $m noatime"
        continue
    fi
    if mount -o remount,noatime "$m" 2>/dev/null; then
        log "$m remounted noatime"
    else
        warn "$m remount refused"
    fi
done

step "state"
log "swappiness=$(cat /proc/sys/vm/swappiness 2>/dev/null) (leave at 60; 10 was not measurably better)"
grep -E "MemAvailable" /proc/meminfo 2>/dev/null
cat /proc/pressure/cpu 2>/dev/null
log "If cpu PSI 'some avg10' is above ~10%, something is contending — find it before tuning."
