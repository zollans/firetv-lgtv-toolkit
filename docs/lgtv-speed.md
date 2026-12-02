# Speed work — what was tried, what the numbers say

Target: make the *menus* fast on a 50UR8000AUA (webOS 10.3.1, 4× 1.0 GHz, 1.2 GB RAM,
no higher CPU OPP exists). Goal is UI responsiveness, not streaming.

## Method (and its limits)

A small SSAP benchmark script (not included here) measured close → launch → **actually foreground**, polling over SSAP every
50 ms. This replaced an earlier shell loop that was invalid: `luna-send` from an SSH session has
no luna session on this firmware, so `getForegroundAppInfo` returned nothing, the loop always ran
to its iteration cap, and the "latency" it printed was just the cap (80 iterations ≈ 2.2 s,
200 ≈ 5.5 s). Those numbers were artifacts and are retracted.

Caveats that matter when reading the table:

- Benchmarks are noisy on this box (±50% run to run), and **running them loads apps into 1.2 GB
  of RAM**, which itself slows subsequent runs. Best numbers are taken on a freshly rebooted TV.
- `com.palm.app.settings` is a **transparent overlay** (`"defaultWindowType":"overlay"`,
  `"visible":false`), so it never becomes the foreground app. That path is **not measurable
  this way**, and it is the case that matters most (Settings over HDMI input).
- PSI readings were inconsistent with observed idle CPU (85% idle while `cpu some avg10=33`), so
  PSI is treated as a rough signal here, not gospel.

## Results

| Change | Effect | Verdict |
|---|---|---|
| Kill `admanager`, `uploadd`, `rdxd`, `remotelogger`, `update` | +17 MB free, five processes gone | **kept** — small, no downside |
| Blackhole 61 hostnames (ad/ACR/telemetry/OTA) | endpoint connect 10–20 ms instead of DNS-timeout seconds | **kept** — the real anti-stall win |
| Hide 14 ad/ACR/update apps via `blockedSystemAppList` | fewer launcher tiles / no ad overlays | **kept** |
| Disable preloads (`lgchannels`, `browser`) | frees RAM | **kept** |
| `chrt -f 20` on `surface-manager` + `flutter-client` | cpu PSI 3.5% → **33%**, browser 1.9 s → 3.1 s | **reverted** — RT priority starves the box |
| `zram` 384 MB swap + `swappiness=10` | PSI 33%, browser 3.2 s; nothing was IO-bound to begin with | **reverted** (zram off) |
| `vfs_cache_pressure=50`, `page-cluster=0`, `read_ahead=1024` | PSI 33%, home 2.5 s | **reverted** |
| `noatime` on `/var`, `/media` | neutral | **kept** — harmless |

Lesson: the box is **not** CPU/IO/memory-bound at idle (PSI all < 5%). Menu cost is per-app init
on a 1 GHz core plus compositing over a live HDMI plane. It is a "do less work" problem, not a
kernel-tuning problem. `30-tune.sh` now only applies `noatime` and documents the rejects.

## Baseline numbers (settled, stock runtime)

| App | Warm | Notes |
|---|---|---|
| Home | **30–190 ms** | the launcher itself is already fast |
| Browser | 1.5–2.3 s (clean), 3.1 s (after heavy testing) | app init dominates |
| YouTube | 1.7 s warm / 4.1 s cold | |

## Why Settings takes 3–6 s

Measured from `/var/log/messages` (SAM `NL_APP_LAUNCH_BEGIN` to LSM `NL_VSC` visible), after a
fresh boot:

| Open | Time |
|---|---|
| Full Settings (`com.palm.app.settings`), first open after boot | 5.9 s |
| Full Settings, each later open | 3.2–3.8 s |
| Quick Settings (`com.webos.app.quicksettings`, the remote's MENU key) | ~1 s |

The full Settings app is a WAM web app, and WAM tears it down on EXIT, so every open reloads it
from scratch. The two things that would keep it warm are out of reach:

- SAM reads `com.webos.applicationManager.keepAliveApps` from configd **only at startup**.
  `setConfigs` at runtime is accepted but changes nothing, so the kit's keep-warm step was removed.
- WAM's local code cache is turned off (`DISABLE_BLINK_FEATURES` includes `LocalResourceCodeCache`)
  in the read-only `/etc/systemd/system/scripts/webapp-mgr.sh`.

Changing either means overlaying read-only files before SAM and WAM start. The Homebrew Channel
hook runs after them, and moving earlier would mean touching the RootMyTV chain, which is off-limits.
The practical fix is to use Quick Settings for picture, sound and input.

**Netflix preload loop (fixed).** preloadmanager relaunched `netflix` every ~7 s after boot (34
attempts in one log). `20-speed.sh` now turns its preload off in
`/var/preferences/webos-preload-manager-conf.json` (backup in `/var/lib/lg-speed/backup/`). After
a reboot: 0 launches.

This supersedes lever 1 below: Settings does spawn a process, and its launch is in the system log.

## The actual bottleneck for "Settings over HDMI"

With an HDMI input active, the top CPU consumers are not the UI:

```
pqcontroller   ~7.9% of one core   (picture quality, TruMotion)
hdmi_task      ~2.2%
ksoftirqd / micomservice / iconnectivity  ~5% each
```

**Correction (later):** the `"smooth"` value quoted earlier lives in
`/var/luna/preferences/twinTv` under `originalVividValue` — a pristine copy of the **Vivid**
preset, not the live setting. Reading the real values over the privileged SSAP settings path
shows the TV in `hdrStandard`, where `truMotionMode` is **not in the settings DB at all**
("There is no matched result from DB"); writing it is accepted but never persists. So in HDR
mode there is no motion interpolation to disable, and the earlier "burning cycles interpolating" claim
does not hold for the current state. TruMotion is configurable only in SDR picture modes.

**What was actually applied** (HDR Standard, via SSAP `setSystemSettings`, read back):

```
dynamicContrast=off  dynamicColor=off  superResolution=off  noiseReduction=off
mpegNoiseReduction=off  smoothGradation=off  colorGamut=auto  sharpness=10
```

`pqcontroller` CPU after: 9.5% of one core, vs 7.9% before — i.e. **no measurable win**; the
picture pipeline runs regardless. These changes are kept because they are a picture-quality
preference, not because they made anything faster.

To apply the same to SDR: switch to an SDR source and re-run
`python3 lgtv/tools/priv_settings.py <tv-ip> write picture ...` — TruMotion will exist there and can be set
to `off`.

Further levers, in order:

1. **Live capture of the real path.** That panel can't be triggered over SSAP (launching
   `com.palm.app.settings` spawns no process; the remote's Settings button is handled inside
   `surface-manager`). Profile it by sampling `top -b`, PSI and ftrace for ~15 s **while the
   button is pressed** — that identifies the true hot path instead of guessing.
2. **Turn off the rest of the PQ stack** if unused: Deep Color, AI Picture, Real Cinema, noise
   reduction. Each reclaims CPU from the video pipeline.
3. **Replace the home shell** with a minimal one. The only path to "much faster" rather than
   "a bit snappier", because it deletes work instead of tuning it.
4. **Leave the kernel alone.** Every runtime knob tried made it worse; the factory settings are
   already right for this SoC.

## Firmware updates: blocked, verified

```
snu.lge.com      blocked      su.lge.com       blocked
su-ssl.lge.com   blocked      snu-dev.lge.com  blocked
su-dev.lge.com   blocked      nsu.lge.com      blocked   <- was the last gap
/usr/sbin/update binary masked, process dead
/var/luna/preferences/webosbrew_block_updates present
uploadd/rdxd spools mounted read-only
```

Still outstanding by design: the hardcoded OTA fallback IP in `/usr/sbin/update` cannot be blocked
on-device (no `ip_tables` module in this kernel) — it needs a router firewall rule.
