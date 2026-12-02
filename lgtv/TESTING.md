# Testing notes

No TV was available, so the scripts were validated two ways: POSIX syntax
checks, and an end-to-end run against a **fixture tree** that mimics the parts of
a rooted webOS filesystem the scripts touch. `ROOT` makes every script operate
inside that tree instead of `/`, and skips mounts/luna calls, so the file logic
and rollback can be exercised on a laptop.

```sh
cd lgtv
FIX="$PWD/.fixture"
mkdir -p "$FIX"/{etc,var/luna/preferences,var/lib/webosbrew/init.d,\
var/preferences/com.webos.applicationManager/blockedSystemAppList,\
var/spool/uploadd/pending,tmp,media/system/apps/usr/palm/applications/com.webos.app.adoverlay,\
mnt/lg/cmn_data/acr/data}
printf '127.0.0.1\tlocalhost\n' > "$FIX/etc/hosts"
printf '{"blocked_system_applist":["com.lg.regional.block"]}\n' \
  > "$FIX/var/preferences/com.webos.applicationManager/blockedSystemAppList/USA.json"
printf '{"voiceAllowed":true,"usageCare":true,"watchedListCollection":"on"}\n' \
  > "$FIX/var/luna/preferences/option"
printf '{"homePromotion":"on","aiNudge":"on","launchEulaByHome":true}\n' \
  > "$FIX/var/luna/preferences/general"
printf '{"eulaStatus":{"networkAllowed":true},"eulaInfo":[{"accepted":true}]}\n' \
  > "$FIX/var/luna/preferences/eula"
printf '{"allowedApps":{"com.webos.app.lgchannels":true}}\n' \
  > "$FIX/var/preferences/webos-preload-manager-conf.json"
mkdir -p "$FIX/media/system/apps/usr/palm/applications/com.webos.app.adoverlay"
printf '{"id":"com.webos.app.adoverlay","visible":true}\n' \
  > "$FIX/media/system/apps/usr/palm/applications/com.webos.app.adoverlay/appinfo.json"

export ROOT="$FIX"
sh scripts/10-lockdown.sh --apply --decline-consent
sh scripts/20-speed.sh --apply
sh scripts/30-verify.sh
sh scripts/90-rollback.sh --apply
```

## Assertions that were checked

| Assertion | Result |
|---|---|
| every script parses under `sh -n` | pass |
| dry run writes **nothing** (whole-tree hash before/after) | pass |
| apply produces 60 blocked names (55 telemetry + 5 OTA), each with an IPv6 line | pass |
| second apply is idempotent (no duplicate lines, `hosts.orig` untouched) | pass |
| `--no-ota` produces 55 names and no OTA entries | pass |
| LG's own pre-existing `blocked_system_applist` entry survives | pass |
| `--decline-consent` flips `option`/`general` keys and the eula `accepted` flag | pass |
| ACR opt-out marker written | pass |
| generated init.d hook is valid shell and points at the persistent copy | pass |
| `--boot` re-applies hosts without reinstalling hooks | pass |
| rollback restores consent files byte-for-byte | pass |
| rollback removes our ids and leaves LG's entry | pass |
| rollback removes both hooks | pass |
| `30-verify.sh` exits 1 when nothing is mounted | pass |
| `--kill-daemons` path does not crash in fixture mode | pass |

## Bugs the fixture run caught (all fixed)

1. **Dry run was writing.** `build_hosts` created `hosts.orig`/`hosts.block`
   before checking `--apply`. Now guarded; asserted by whole-tree hashing.
2. **State dir never created.** `note()` appended to a nonexistent
   `state/` directory; the error was silently swallowed. Now creates lazily.
3. **`awk` with `return` outside a function.** The blocked-app-list parser
   carried over from the community script dies fatally on BSD/macOS `awk`
   (`return not in function`) — which meant the parser returned empty and
   **silently wiped LG's regional block entry**. Rewritten with nested `if`s.
4. **Rollback reconstructed relative paths.** Underscore→slash mapping dropped
   the leading slash, so `rpath` produced `.fixturevar/...` and no consent file
   was ever restored. Mapped to `/var/...` and hardened `rpath` for both forms.
5. **Unbound `DEST` under `set -u`.** `backup_once` defaulted to `$DEST/backup`
   in a script that never sets `DEST`, aborting rollback mid-run.
6. **Multi-line `sed` expressions.** A backslash-newline continuation inside
   single quotes is not a continuation; BSD sed rejects it (`newline can not be
   used as a string delimiter`). Collapsed to one line.
7. **`sed -i` portability.** GNU (`-i`), BSD (`-i ''`) and busybox behave
   differently. Replaced with `sed_replace` (temp file + rename), which also
   cannot leave a half-written prefs file.

## What is *not* tested — verify on the TV

These depend on the actual firmware and cannot be simulated:

- `mount --bind` of a file over `/etc/hosts` on the read-only overlay
  (this is the same technique Homebrew Channel uses, so the risk is low but the
  behaviour is version-specific). Check with `cat /etc/hosts` and
  `awk '$2=="/etc/hosts"' /proc/mounts`.
- `mount -t tmpfs` over the spool dirs, and whether `uploadd`/`rdxd` recreate
  them more aggressively than expected.
- `settingsservice` key names per firmware. The script skips unknown keys and
  reports them; if `acr2` is still active after `--decline-consent`, the key
  names on your build differ.
- `setPreloadPolicy` accepting the payload, and the preload manager's
  `allowedApps` map being where this firmware persists it.
- init.d execution under `run-parts` (no dots in the filename), and the hook's
  own output in `/var/lib/webosbrew/../lg-lockout/boot.log` after a reboot
  (i.e. `/var/lib/lg-lockout/boot.log`).

Suggested first run on hardware, in this order:

```sh
sh 00-preflight.sh                       # capture this
sh 10-lockdown.sh                        # read the plan, expect skips
sh 10-lockdown.sh --apply
sh 30-verify.sh
ssh root@<tv> cat /var/lib/webosbrew/init.d/10-lg-lockout
reboot
sh 30-verify.sh                          # after reboot: hooks must have run
```

Keep the preflight and verify output; if something fails, that pair says which
layer and why.
