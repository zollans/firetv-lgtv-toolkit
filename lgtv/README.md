# LG webOS TV: root, lockdown, no update pop-ups, faster menus

Tested on an **LG 50UR8000AUA** (2023 set, upgraded to **webOS 10.3.1**, 1.2 GB RAM). The scripts
are POSIX `sh` and run on the TV as root. Everything they change is backed up and reversible, and
nothing on the read-only system partition is ever written.

| Step | Needs | Tool |
|---|---|---|
| 1. Root, plus Homebrew Channel and SSH | a rootable firmware | see [Root](#1-root) |
| 2. Lock down telemetry, ads/ACR, OTA | root | `scripts/10-lockdown.sh` |
| 3. Speed: preloads, promos, bloat apps | root | `scripts/20-speed.sh` |
| 4. Stop the "new software version" pop-up | SSAP access to the TV | `tools/priv_settings.py`, `tools/decline_terms.py` |
| 5. Verify, or roll back | root | `scripts/30-verify.sh`, `scripts/90-rollback.sh` |

The long-form guide, with every rooting path and the trade-offs of each block, is
[docs/lgtv-guide.md](../docs/lgtv-guide.md).

## 1. Root

Rootability depends on the **firmware build date**, not on how old the model is. Check
[cani.rootmy.tv](https://cani.rootmy.tv) first.

- **Older firmware:** use the community autoroot tools (faultmanager, SlopBro, DejaVuln). They
  install Homebrew Channel (HBC) for you. See [docs/lgtv-guide.md](../docs/lgtv-guide.md).
- **webOS 10.3.1 (late 2026):** those are patched. The pre-auth `sync-demo` chain published by
  SSD Secure Disclosure still worked, with no Developer Mode, PIN, account or USB stick. Put its
  PoC in `vendor/ssd/` ([vendor/README.md](vendor/README.md)); then `relock.sh` roots the TV and
  applies this kit in one go:

```bash
TV_IP=<tv-ip> MAC_IP=<this-computer-ip> ./relock.sh
```

How the chain works, and what failed before it, is in
[docs/lgtv-rooted-notes.md](../docs/lgtv-rooted-notes.md) and
[docs/lgtv-no-root.md](../docs/lgtv-no-root.md).

Once you have root, turn on HBC's SSH with **key-only** login (put your public key in
`/home/root/.ssh/authorized_keys`) and keep HBC's telnet **off**: by default it is an
unauthenticated root shell on your LAN.

## 2–3. Lockdown and speed

Copy the scripts to the TV and run them there:

```bash
tar -czf - scripts | ssh root@<tv-ip> 'rm -rf /tmp/scripts; cd /tmp && tar xzf -'
```

```bash
ssh root@<tv-ip>
```

```sh
cd /tmp/scripts
sh 00-preflight.sh                       # read-only: model, firmware, root state, daemons
sh 10-lockdown.sh                        # dry run: prints the plan
sh 10-lockdown.sh --apply --kill-daemons
sh 20-speed.sh --apply
sh 30-verify.sh                          # PASS/FAIL list
```

What you get:

- **61 LG telemetry, ad and OTA hostnames blackholed** through a bind-mounted `/etc/hosts`.
- **Daemons masked:** `uploadd`, `rdxd`, `admanager`, `acr2`, `remotelogger` and the firmware
  updater `update`, by binding an empty file over each binary. `acr2` ignores SIGTERM, so the kit
  falls back to `kill -9`.
- **Upload spools read-only**, HBC's own update blocker on, Live Plus (ACR) and home promotions off.
- **14 ad/ACR/update-nag apps hidden** through LG's own `blockedSystemAppList`.
- **Preloads off** for LG Channels, the browser and Netflix. Netflix was being relaunched every
  ~7 s after boot.
- **Boot hooks:** both scripts install themselves under `/var/lib/webosbrew/init.d`, so HBC
  re-applies everything about a minute after each boot. Re-running them is safe: mounts that
  are already in place are skipped.

Options worth knowing: `--no-ota` leaves firmware updates alone; `--decline-consent` also flips
the consent flags in `/var/luna/preferences` (backed up, medium confidence);
`20-speed.sh --aggressive` also hides promotional launcher tiles.

## 4. Stop the "latest software version is available" pop-up

After a **full boot**, LG's updater checks at about 45 s, but HBC (and so the boot hooks) only
starts at about 51 s. The hooks can't stop that one check, and the updater raises its pop-up
even with Auto Update off. Two fixes, both tested across a full reboot:

**Quick Start+ on.** Power-off becomes standby, so full boots only happen after a power cut or
a reboot:

```bash
uv run --with websockets python tools/priv_settings.py <tv-ip> write option quickStartMode=on
```

**Decline LG's terms of use.** The updater skips its automatic check when
`generalTermsAllowed` is false. LG's `eula-service` rebuilds that flag at boot from the
per-agreement records, so this script clears both:

```bash
uv run --with websockets python tools/decline_terms.py <tv-ip> show
```

```bash
uv run --with websockets python tools/decline_terms.py <tv-ip> apply
```

What it costs: LG's own smart features (Content Store, LG Channels, LG voice, ads) need the terms,
and Home shows a terms reminder on its top row. On the test set the TV's own apps weren't used
for streaming (a Fire TV was), so check the apps you rely on afterwards. To undo it on the TV: **Settings > General > System > Additional Settings > User Agreements**.

Both tools need SSD's PoC in `vendor/ssd/` (see [vendor/README.md](vendor/README.md)); they use
its first stage to get a SECURE-tier SSAP key.

A router block is optional after this. Most ISP gateways filter by IP only, and LG's update
hosts sit on rotating CDN addresses. The one stable address, which `/etc/hosts` can't cover, is
LG's hardcoded fallback `156.147.69.32`. If your router runs dnsmasq,
`blocklists/dnsmasq-lg-telemetry.conf` blocks everything by name.

## Why Settings still takes 3–6 s

| Open | Time |
|---|---|
| Full Settings (`com.palm.app.settings`), first open after boot | ~6 s |
| Full Settings, each later open | 3.2–3.8 s |
| **Quick Settings** (the remote's MENU key) | **~1 s** |

The full Settings app is a web app that the TV reloads from scratch on every open. Keeping it
resident would mean changing read-only system configuration before the app manager starts,
which the boot hooks run too late to do. Use Quick Settings for picture, sound and inputs.
Details: [docs/lgtv-speed.md](../docs/lgtv-speed.md).

## Tools

| Tool | What |
|---|---|
| `tools/lgtv.py` | stdlib-only SSAP client: pair once, launch apps, read settings (`LGTV_HOST=<tv-ip>`) |
| `tools/priv_settings.py` | read and write protected settings over a SECURE-tier key |
| `tools/decline_terms.py` | show or decline LG's user agreements |
| `relock.sh` | root over the pre-auth chain and re-apply the kit |
| `blocklists/` | hosts lists and dnsmasq rules |

## Roll back

```sh
sh /tmp/scripts/90-rollback.sh --apply     # drops mounts, restores settings, consent and hidden apps
rm -f /var/luna/preferences/webosbrew_block_updates
reboot
```

A factory reset removes root and every change here (and all apps).

## Security notes

- Keep root SSH key-only. HBC's placeholder password is `alpine`.
- Your SSH key and any SSAP pairing or SECURE keys are credentials to your TV. They are
  gitignored here; delete them when you no longer need remote access.
- `luna-send` from an SSH shell is unreliable on webOS 10, so anything that needs the luna bus
  runs from the boot hooks or over SSAP instead.
