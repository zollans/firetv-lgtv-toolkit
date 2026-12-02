# De-LG-ing an LG webOS TV

Root it, cut the telemetry and OTA, and make the menus less painful.

**Status:** the scripts were first validated against a fixture tree ([TESTING.md](../lgtv/TESTING.md)),
then run on a rooted LG 50UR8000AUA with webOS 10.3.1. The commands are the late-2026 working
paths from the webOS homebrew community, and every step is reversible.

For what actually worked on webOS 10.3.1 (rooting, boot hooks, the update popup) see
[lgtv-rooted-notes.md](lgtv-rooted-notes.md). [lgtv-no-root.md](lgtv-no-root.md) keeps the failure
analysis of every chain that did not work and the no-root fallback plan.

**Read this first, because it decides everything:**

> Rootability is a function of **firmware build date**, not of your model being
> "new" or "old". LG has been actively patching the exploits: faultmanager is
> patched on essentially all current webOS 5/6/7/9 firmware, and SlopBro was
> killed on webOS 10/11 in **October 2026**. Check
> [cani.rootmy.tv](https://cani.rootmy.tv) for your exact model + firmware
> before you start. If you are patched, Phase 2's network layer still removes
> nearly all telemetry — you just don't get on-device enforcement.

---

## 0. The 60-second version

From `lgtv/scripts/` on the TV (or paste each file in over telnet/SSH):

```sh
sh 00-preflight.sh                     # what is this set?

# if rootable, root it (phase 1), then:
sh 10-lockdown.sh                      # plan: telemetry, ACR, OTA
sh 10-lockdown.sh --apply
sh 20-speed.sh --apply                 # preloads, promos, ad/ACR apps
sh 30-verify.sh                        # PASS/FAIL proof

# unhappy? everything came from these two:
sh 90-rollback.sh --apply
```

Rule that keeps you out of trouble: **never write to system partitions.** The
kit only uses bind mounts, Homebrew Channel hooks, and LG's own settings. If you
start editing the rootfs you can brick the TV in a way a factory reset will not
fix ([rootmy.tv/warning](https://rootmy.tv/warning)).

---

## 1. Phase 0 — identify the set

```sh
sh 00-preflight.sh
```

It prints model, firmware, webOS version, root/homebrew state, RAM, free
storage, which LG daemons are running, and whether the OTA/telemetry hosts still
resolve. It does not print serial numbers or MACs. Use that output to pick the
phase-1 path below.

Marketing name → internal version, for reading exploit docs:

| Marketing | Internal | Notes |
|---|---|---|
| webOS 4.0 / 4.5 | 4.x | oldest still-worth-rooting; least patched |
| webOS 5.0 / 6.0 | 5.x / 6.x | 2020–2021 sets |
| webOS 22 / 23 / 24 | 7.x / 8.x / 9.x | 2022–2024 sets |
| webOS 25 / 26 | 10.x / 11.x | 2025–2026 sets |

## 2. Phase 1 — root

All paths start the same way: install **Developer Mode** from the Content Store,
turn it on, enable **Key Server**, note the 6-character passphrase, and find the
TV's IP (Settings → Network).

### A. faultmanager — webOS 4.0 through 10.0, unpatched firmware

The best-supported path, and it installs Homebrew Channel for you.

```sh
# laptop; needs the webOS CLI (ares) once, to set the device up with the
# passphrase, or use plain ssh with the downloaded key
curl -s http://<tv-ip>:9991/webos_rsa -o webos_rsa
ares-setup-device -a tv -i "username=prisoner" -i "port=9922" \
  -i "privatekey=$PWD/webos_rsa" -i "passphrase=<6-char>" -i "host=<tv-ip>"

curl -L -o /tmp/autoroot.sh -- \
  https://raw.githubusercontent.com/throwaway96/faultmanager-autoroot/refs/heads/main/autoroot.sh
scp -P 9922 /tmp/autoroot.sh prisoner@<tv-ip>:/tmp/
ssh -p 9922 prisoner@<tv-ip> 'sh /tmp/autoroot.sh'
```

Wait for `Payload complete`. A segfault in the log is expected — that *is* the
exploit. ([repo](https://github.com/throwaway96/faultmanager-autoroot))

### B. SlopBro — webOS 4 through 11, firmware built before ~2026-10-10

```sh
git clone https://github.com/throwaway96/slopbro && cd slopbro
python3 slopbro.py <tv-ip>          # accept the pairing prompt on the TV
```

Needs Python 3.8+, TV and laptop on the same LAN, TV idle (close Plex/Netflix).
A failed attempt does not harm the TV. ([repo](https://github.com/throwaway96/slopbro))

### C. dejavuln — webOS 3.5+, older firmware

For 3.5/4.x where faultmanager's version range doesn't reach. Patches are being
rolled out from recent models downward. ([repo](https://github.com/throwaway96/dejavuln-autoroot))

### After either

1. **Uninstall the Developer Mode app before the first reboot.** Not optional:
   rebooting with it installed can wipe your apps, and re-installing it while
   rooted is worse.
2. Reboot. Homebrew Channel should appear with root status `ok`.
3. Homebrew Channel → Settings: enable **SSH server**, add your public key,
   enable **Block system updates**.
4. Confirm: `ssh root@<tv-ip> id` → `uid=0(root)`.

Never accept an OS update once rooted: it will usually remove root, and you may
not be able to re-root. That is the whole reason for Phase 2.

### If you are patched and nothing works

Skip to Phase 2's **router layer**. You lose: on-device hosts enforcement,
consent-file edits, preload tuning, daemon neutering. You keep: all DNS/network
telemetry blocking, LG's own manual privacy toggles, and the Content Store. On a
patched 2024+ set this is the realistic end state, and it still kills the
overwhelming majority of phone-home traffic.

## 3. Phase 2 — lockdown

Do the router layer first. It is the only layer that survives a TV reboot, a
factory reset, and a re-root, and the only one that can block LG's hardcoded OTA
fallback IP.

### Layer 1 — router / DNS (no root needed)

Import `blocklists/dnsmasq-lg-telemetry.conf` into dnsmasq, Pi-hole or AdGuard
Home. Then two firewall rules the domain block cannot replace:

```
reject tcp 156.147.69.32:8080     # hardcoded OTA fallback in /usr/sbin/update
reject tcp 54.186.247.229:443     # observed sdx telemetry (moves; treat as a start)
reject udp/tcp 53 from the TV to anything but your resolver
```

That last rule matters: some firmware hardcodes a public resolver, which would
otherwise walk straight around your blocklist.

### Layer 2/3 — on-device (root)

```sh
sh 10-lockdown.sh             # plan
sh 10-lockdown.sh --apply
```

What it does:

1. snapshots pristine `/etc/hosts`, then bind-mounts a generated blocklist over
   it (hosts sits on a read-only overlay, so this is the only way to change it —
   same technique Homebrew Channel uses)
2. enables Homebrew Channel's own update blocker
   (`/var/luna/preferences/webosbrew_block_updates`)
3. mounts read-only tmpfs over the `uploadd`/`rdxd` spool dirs, so crash and
   analytics data cannot even be staged
4. switches off ACR (`Live Plus`) and home promotions through settingsservice
5. installs `/var/lib/webosbrew/init.d/10-lg-lockout`, which reasserts all of
   it every boot (init.d scripts run as root from Homebrew Channel's startup
   hook — filenames must have no dots, or `run-parts` skips them)

Optional flags:

| Flag | Effect | Why you might not want it |
|---|---|---|
| `--no-ota` | telemetry only | you want firmware updates |
| `--kill-daemons` | bind empty files over `uploadd/rdxd/admanager/acr2/care365` | a respawn loop would cost CPU; check `ps` churn after |
| `--decline-consent` | flip consent flags in `/var/luna/preferences/{eula,option,general}` | file shapes vary by version; medium confidence, backed up. Declining can re-trigger EULA prompts |

`--decline-consent` is off by default on purpose. Blocking the network stops the
data leaving; declining the consent removes LG's *authorization*. The second is
better legally/politically, the first is more reliable technically. Do both if
the EULA prompt coming back doesn't bother you.

## 4. Phase 3 — speed

```sh
sh 20-speed.sh --apply                 # safe set
sh 20-speed.sh --apply --aggressive    # also hides promo/launcher tiles
```

**Where the time actually goes**, in order of impact:

1. **The launcher waiting on the network.** Home paint blocks on ad,
   recommendation and CDP calls. Blackholing them makes each request fail in
   microseconds instead of waiting for a timeout — usually the most visible
   improvement, and it comes from `10-lockdown.sh`, not from this script.
2. **Preloaded apps.** webOS keeps LG Channels and the browser resident whether
   you open them or not. Killing the preloads is the real RAM win.
3. **Ad/ACR apps burning CPU in the background** (`adoverlay`, `acr2`, `sdx`).
4. **Home-screen promo surfaces** that fetch on every wake.
5. **Storage.** Under ~10% free, webOS gets noticeably sluggish. The script
   reports your headroom.

What it does: turns off promotions/sports alerts/nudges/recommendations, disables
preloads for LG Channels and the browser (plus the persisted preload config),
hides ad/ACR/update-nag apps via LG's own per-region `blockedSystemAppList`
mechanism, and reasserts it at boot via `50-lg-speed`.

Manual toggles no script sets reliably:

- General → TV Management → **Quick Start+ → OFF** (an always-on network stack
  in standby is how the TV phones home at 3 a.m.)
- General → **Live Plus (ACR) → OFF**
- General → Home Settings → **Home Promotion → OFF**
- AI / Voice Recognition → OFF if unused
- uninstall store apps you never open

**Honest expectation:** this buys you a home screen that paints without a
network stall, ~50–150 MB of RAM back, and less background churn. It does not
make a 2019 SoC decode faster. If menus are still slow after this, the ceiling is
the hardware, not the software.

## 5. Verify and roll back

```sh
sh 30-verify.sh           # PASS/FAIL per check, exit 1 on any FAIL
sh 90-rollback.sh --apply # undo, in reverse; --keep-updates keeps OTA blocked
```

Factory reset is the nuclear option: it removes root, Homebrew Channel and every
change above (and all your apps). It is also what you do before selling the TV.

## 6. Tradeoffs — what breaks

| Blocked | Breaks |
|---|---|
| `nextlgsdp.com`, `*.lgtvcommon.com` | voice **search**, recommendations, sports nudges, "AI" surfaces |
| `lgsmartad.com` + ad domains | ad overlays, ACR, sponsored tiles (the point) |
| `ngfts.lge.com` family | AI/LLM features |
| `snu/su/su-ssl.lge.com` | firmware updates (the point) |
| `lgtviot.com`, `lgthinq.com` (not default) | ThinQ app, IoT, mobile connect |
| `lgsmartweb.com` (not default) | voice search backend; local voice control still works |
| `lgtvsdp.com`, `lgappstv.com` (not default) | **Content Store and app installs** |
| `nsu.lge.com` (not default) | may be required for OTA on newer firmware, but field reports say blocking it can break store search |

`/etc/hosts` has no wildcards, so every subdomain is listed explicitly. At the
DNS layer you can wildcard, which is why the dnsmasq file is much shorter.

## 7. Limits and risks

- **Warranty/support**: rooting is visible to LG support; they may refuse
  service. It is your hardware, but that is the practical cost.
- **Bricking**: only if you write to system partitions. This kit doesn't.
- **Updates can undo everything** (and on a patched build you may not get root
  back). Block OTA at the router, not just on the TV.
- **The hardcoded IP** in `/usr/sbin/update` defeats hosts/DNS blocking. Router
  firewall or nothing.
- **Homebrew failsafe flag** (`/var/luna/preferences/webosbrew_failsafe`) makes
  every init.d hook inert. If your tweaks mysteriously stop applying, check it.
- **Dev Mode app** must stay uninstalled once rooted.
- **Factory reset** wipes root and all of this. The router layer survives.

## 8. Files

Paths are relative to `lgtv/` in this repo.

| Path | What |
|---|---|
| `scripts/00-preflight.sh` | read-only inventory + rootability verdict |
| `scripts/10-lockdown.sh` | telemetry, ACR consent, OTA, spool lockout, boot hook |
| `scripts/20-speed.sh` | settings, preloads, bloat hiding, boot hook |
| `scripts/30-verify.sh` | PASS/FAIL checks |
| `scripts/90-rollback.sh` | reverse everything |
| `scripts/common.sh` | shared helpers (sourced) |
| `blocklists/telemetry-domains.txt` | curated telemetry/tracking/ads |
| `blocklists/ota-domains.txt` | firmware update endpoints |
| `blocklists/dnsmasq-lg-telemetry.conf` | router-level rules |
| `TESTING.md` | what was validated, and the bugs that got fixed |
| `tools/priv_settings.py`, `tools/decline_terms.py` | privileged settings over SSAP (needs the SSD PoC) |
| `tools/lgtv.py` | plain SSAP client (pairing prompt, launch apps) |
| `relock.sh` | re-root and re-apply over the pre-auth chain |

## 9. Sources

- [webosbrew.org](https://www.webosbrew.org/) and the
  [rooting guide](https://www.webosbrew.org/rooting/) — the community that did
  the actual work
- [cani.rootmy.tv](https://cani.rootmy.tv) — firmware vulnerability check
- [faultmanager-autoroot](https://github.com/throwaway96/faultmanager-autoroot),
  [slopbro](https://github.com/throwaway96/slopbro),
  [dejavuln-autoroot](https://github.com/throwaway96/dejavuln-autoroot)
- [Homebrew Channel](https://github.com/webosbrew/webos-homebrew-channel) —
  block-updates flag, init.d hooks, root exec service
- [webos-debloat](https://gist.github.com/lucataco/7c303b443934008a9031a55cfca552ec) —
  the preload/blocklist mechanisms this kit reuses (MIT)
- [pwnLG](https://github.com/switchboy/pwnLG) — bind-mount blocking patterns,
  `nsu.lge.com` caveat
- [Level1Techs: Locking LG out of a rooted webOS TV](https://forum.level1techs.com/t/lg-tv-block-mini-how-to/255178)
  — endpoint map, hardcoded OTA IP, what survives reboot vs factory reset
- [lg-tv-blocklist](https://github.com/furkan-bayrak/lg-tv-blocklist) — curated
  domain lists (CC BY 4.0)
