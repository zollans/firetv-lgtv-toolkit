#!/bin/sh
# common.sh -- shared helpers for the lg-tv kit (POSIX sh, sourced, not run)
#
# Testability: set ROOT=/path/to/fixture to run every script against a fake
# tree instead of /. In that mode root/mount/luna operations are skipped and
# file writes go to $ROOT, so the file-generation logic can be exercised on a
# laptop. See TESTING.md.
#
# Every script is non-destructive by default. `--apply` is required to write.

ROOT=${ROOT:-}
DRY_RUN=${DRY_RUN:-1}
log()  { printf '[lg-tv] %s\n' "$*"; }
warn() { printf '[lg-tv] WARN: %s\n' "$*" >&2; }
die()  { printf '[lg-tv] ERROR: %s\n' "$*" >&2; exit 1; }

# path with the (optional) fixture root prefixed
rpath() { # absolute path, prefixed with the fixture root if one is set
    case $1 in
        /*) printf '%s%s' "$ROOT" "$1" ;;
        *)  printf '%s/%s' "$ROOT" "$1" ;;
    esac
}

have() { command -v "$1" >/dev/null 2>&1; }

require_root() {
    [ -n "$ROOT" ] && return 0
    [ "$(id -u 2>/dev/null)" = "0" ] || \
        die "must run as root on the TV: ssh root@<tv-ip> then re-run"
}

# Run a state-changing command, or just print it when DRY_RUN=1.
# Usage: act mount --bind /a /b
act() {
    if [ "$DRY_RUN" = "1" ]; then
        log "DRY: $*"
        return 0
    fi
    "$@"
}

# luna-send wrapper. Prints the JSON reply (may be empty). Returns 0 only when
# the reply contains returnValue:true.
luna() { # <uri> <json>
    have luna-send || return 1
    _out=$(luna-send -n 1 "$1" "$2" 2>/dev/null) || { printf '%s' "$_out"; return 1; }
    printf '%s' "$_out"
    case $_out in
        *'"returnValue":true'*|*'"returnValue": true'*) return 0 ;;
    esac
    return 1
}

# Extract the first string value for a key from a flat JSON blob.
json_val() { # <key>  (JSON on stdin)
    sed -n "s/.*\"$1\"[[:space:]]*:[[:space:]]*\"\([^\"]*\)\".*/\1/p" | head -n 1
}

# Back a file up exactly once, preserving the original.
backup_once() { # <abs path> [dest dir]
    _f=$(rpath "$1")
    _d=${2:-${DEST:-/tmp/lg-tv-backup}/backup}
    [ -f "$_f" ] || return 0
    _b="$_d/$(printf '%s' "$1" | tr '/' '_').orig"
    [ -e "$_b" ] && return 0
    mkdir -p "$_d" 2>/dev/null || { warn "cannot create $_d"; return 1; }
    cp -p "$_f" "$_b" 2>/dev/null || { warn "cannot back up $1"; return 1; }
    log "backup $1 -> $_b"
}

# Source (device) of whatever is mounted on a mountpoint, '' if none.
mounted_source() { # <mountpoint>
    [ -r /proc/mounts ] || return 0
    awk -v mp="$1" '$2 == mp { s = $1 } END { printf "%s", s }' /proc/mounts 2>/dev/null
}

is_mounted_from() { # <mountpoint> <source>
    [ "$(mounted_source "$1")" = "$2" ]
}

# Make sure a directory exists and is writable.
need_dir() { # <path>
    [ -d "$(rpath "$1")" ] && return 0
    act mkdir -p "$(rpath "$1")" || die "cannot create $1"
    [ "$DRY_RUN" = "1" ] || [ -d "$(rpath "$1")" ] || die "cannot create $1"
}

# Read a settings-service value. Prints value, returns 1 if unreadable.
get_setting() { # <category> <key>
    _j=$(luna luna://com.webos.settingsservice/getSystemSettings \
        "{\"category\":\"$1\",\"keys\":[\"$2\"]}" 2>/dev/null) || return 1
    printf '%s' "$_j" | json_val "$2"
}

# Write a settings-service string value. Returns 1 on failure/skip.
set_setting() { # <category> <key> <value>
    if ! have luna-send; then
        warn "no luna-send: cannot set $1/$2"; return 1
    fi
    luna luna://com.webos.settingsservice/setSystemSettings \
        "{\"category\":\"$1\",\"settings\":{\"$2\":\"$3\"}}" >/dev/null
}

# Resolve a hostname using the TV's own resolver; 0 if it resolves.
resolves() { # <hostname>
    if have getent; then
        getent hosts "$1" >/dev/null 2>&1
    elif have nslookup; then
        nslookup "$1" >/dev/null 2>&1
    else
        return 1
    fi
}

# Is a process running? (busybox-safe)
proc_running() { # <name>
    ps 2>/dev/null | grep -v grep | grep -q "[ /]$1\$"
}

# Parse the blocked-app JSON array (LG's own launcher blocklist format).
# awk/index based so it behaves the same on busybox, GNU and BSD toolchains
# (BSD sed does not handle [^]] bracket expressions the way GNU sed does).
ids_from_list() { # <json file> -> one app id per line
    [ -f "$1" ] || return 0
    awk '
        { buf = buf $0 "\n" }
        END {
            i = index(buf, "\"blocked_system_applist\"")
            if (i > 0) {
                rest = substr(buf, i)
                j = index(rest, "[")
                if (j > 0) {
                    rest = substr(rest, j + 1)
                    k = index(rest, "]")
                    if (k > 0) {
                        n = split(substr(rest, 1, k - 1), p, ",")
                        for (m = 1; m <= n; m++) {
                            gsub(/[ \t\r\n"]/, "", p[m])
                            if (p[m] != "") print p[m]
                        }
                    }
                }
            }
        }' "$1"
}

# Portable "sed -i": write to a temp file and rename. Avoids the GNU/BSD/busybox
# -i divergence and never leaves a half-written file behind.
sed_replace() { # <sed expression> <file>
    _t="$2.tmp.$$"
    if sed "$1" "$2" > "$_t" 2>/dev/null; then
        mv -f "$_t" "$2" && return 0
    fi
    rm -f "$_t"
    return 1
}
