# Fire TV + LG TV toolkit

Scripts and notes for taking back a living-room setup of an **Amazon Fire TV Stick** plugged
into an **LG webOS TV**: less tracking, no ads or update nags, a plain home screen, faster menus,
and a one-press Bluetooth headphones button.

Everything here was run on real hardware, and every change has an undo.

| | Fire TV | LG TV |
|---|---|---|
| Tested on | Fire TV Stick 4K (AFTMM), Fire OS 6.7.1.1 | LG 50UR8000AUA, webOS 10.3.1 |
| Talks over | `adb` over Wi-Fi | SSH as root, plus SSAP (port 3001) |
| Root needed? | No, except one optional run for Wolf/OTA | Yes, for the lockdown |

## What's inside

**Fire TV** ([firetv/](firetv/README.md))

- `debloat.sh`: limits ad tracking, turns off heads-up pop-ups, speeds up animations, and
  disables Amazon's event-tracking, ad-bidding and overlay packages. Snapshot, apply, undo.
- `wolf-home.sh`: makes Wolf Launcher the home screen, and gets you out of the Wolf/Settings
  bounce loop if it happens.
- `auto-root.sh` and `boot-actions.example.sh`: re-run a temporary root after each boot, and use
  it once to hide Amazon's home starter and OTA updater. Exploit not included.
- `bt-button/`: a Gradle-free Android app that adds a **Bluetooth** tile for connecting, pairing
  and auto-reconnecting headphones.

**LG TV** ([lgtv/](lgtv/README.md))

- `scripts/`: on-device kit. Preflight, lockdown (hosts blocklist, daemon masks, read-only
  upload spools, OTA block), speed (preloads, hidden bloat apps), verify and rollback. It
  re-applies itself at every boot through Homebrew Channel.
- `tools/`: SSAP clients for settings, including turning on Quick Start+ and declining LG's
  terms. That combination is what finally stops the "new software version" pop-up.
- `relock.sh`: roots a webOS 10.3.1 set over the public pre-auth chain and applies the kit.
- `blocklists/`: LG telemetry, ad and OTA hostnames, as hosts lists and dnsmasq rules.

**Write-ups** ([docs/](docs/))

- [lgtv-guide.md](docs/lgtv-guide.md): rooting paths by firmware, lockdown layers, trade-offs.
- [lgtv-rooted-notes.md](docs/lgtv-rooted-notes.md): what worked on webOS 10.3.1, boot-hook
  bugs that were fixed, and the update pop-up timeline.
- [lgtv-speed.md](docs/lgtv-speed.md): what makes webOS menus slow, with measurements, and which
  kernel tweaks made it worse.
- [lgtv-no-root.md](docs/lgtv-no-root.md): why the other public chains failed on 10.3.1.

## Quick start

Fire TV (turn on ADB debugging first, see [firetv/README.md](firetv/README.md)):

```bash
export FIRETV=<fire-tv-ip>:5555
```

```bash
firetv/debloat.sh apply
```

```bash
firetv/wolf-home.sh set
```

LG TV, once it's rooted with SSH (see [lgtv/README.md](lgtv/README.md)):

```bash
cd lgtv && tar -czf - scripts | ssh root@<tv-ip> 'cd /tmp && tar xzf -'
```

```bash
ssh root@<tv-ip> 'cd /tmp/scripts && sh 10-lockdown.sh --apply --kill-daemons && sh 20-speed.sh --apply && sh 30-verify.sh'
```

## Not included, on purpose

- **Exploit code.** The Fire TV kernel exploit and SSD's LG PoC belong to their authors.
  [lgtv/vendor/README.md](lgtv/vendor/README.md) says where to get the LG one and where to put it.
- **Credentials.** SSH keys, SSAP pairing keys and SECURE keys are gitignored. Keep yours private.
- **Third-party APKs** such as Wolf Launcher. Download them from their developers.

## Lessons that cost time

- With Wolf as home, **never open the Fire TV's top-level Settings**. Open individual sections.
- On the Fire TV, `com.amazon.logan` is VoiceView (a screen reader), not a logger, and
  `com.amazon.cardinal` is the Alexa Video Player. Don't disable the latter.
- On webOS 10, a boot hook that silently fails looks exactly like "hooks don't run". Copy every
  file a hook sources next to it, and check the hook's own log after a reboot.
- A file bind mount shows its block device in `/proc/mounts`, not its source, so idempotency
  checks must use `mountinfo`. Otherwise every run stacks another bind, and they propagate into
  every app jail.
- Kernel tuning (RT priority, zram, VM knobs) made the LG slower every time. Its menus are slow
  because of per-app startup work, not CPU, I/O or memory pressure.

## Disclaimer

Rooting voids warranties and can brick a device; firmware updates can close these paths at any
time. Use this only on devices you own, at your own risk. Not affiliated with Amazon or LG.

## License

MIT for the code and docs in this repository (see [LICENSE](LICENSE)). Third-party tools it
refers to keep their own licenses.
