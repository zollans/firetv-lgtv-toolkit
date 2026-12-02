# Fire TV: debloat, Wolf Launcher home, temporary root, Bluetooth button

Tested on a **Fire TV Stick 4K (AFTMM, "mantis")** with **Fire OS 6.7.1.1**. Other Fire OS 6
sticks should behave the same; check package names with `debloat.sh status` first.

## Before you start

1. On the TV: **Settings > My Fire TV > Developer options**, turn on **ADB debugging**.
   (If Developer options is hidden, open **About** and click the device name seven times.)
2. Find the TV's IP under **Settings > My Fire TV > About > Network**.
3. On your computer, with `adb` installed:

```bash
export FIRETV=<fire-tv-ip>:5555
```

```bash
adb connect $FIRETV
```

Accept the "Allow USB debugging?" prompt on the TV the first time.

adb over Wi-Fi goes **offline while the stick sleeps**; wake it with the remote first. If adbd
gets stuck closing every connection (`error: closed`, `read failed`), only restarting the Fire TV
fixes it.

## 1. Debloat (no root)

```bash
./debloat.sh status
```

```bash
./debloat.sh apply
```

`apply` saves a snapshot of every setting and the package lists to `firetv/backup/` first
(gitignored), then:

| Change | Setting / package | Stock → after |
|---|---|---|
| Faster window and menu animations | `global window_animation_scale`, `transition_animation_scale`, `animator_duration_scale` | 1.0 → 0.5 (`ANIM=0` for snappiest) |
| Limit ad tracking | `secure amz_limit_ad_tracking` | 0 → 1 |
| No pop-up (heads-up) notifications | `global heads_up_notifications_enabled` | 1 → 0 |
| Ceviche, Amazon's event-tracking pipeline | `com.amazon.ceviche` | disabled |
| Ad bidding and sync service ("Kindle Special Offers") | `com.amazon.kso.blackbird` | disabled |
| Notification and mode-switch overlays | `com.amazon.bueller.notification` | disabled |
| VoiceView screen reader (also stops Back+Menu turning it on by accident) | `com.amazon.logan` | disabled (`KEEP_VOICEVIEW=1` to skip) |

Fire OS refuses to disable these ("protected package"), so only DNS blocking at the router
stops them: `com.amazon.device.crashmanager`, `com.amazon.device.logmanager`,
`com.amazon.device.metrics`, `com.amazon.client.metrics`, `com.amazon.ftvads.deeplinking`.

Leave **`com.amazon.cardinal`** alone: it looks like bloat but is the Alexa Video Player, which
Alexa voice playback needs.

Worth checking in the TV's own menus too (**Settings > Preferences > Privacy Settings** and
**Featured Content**): turn off usage-data collection, app-usage data, interest-based ads, and
video/audio autoplay.

Undo everything:

```bash
./debloat.sh undo
```

## 2. Wolf Launcher as home

Wolf Launcher replaces Amazon's ad-filled home screen with a plain grid of the apps you choose.
Its APK is not included here: download it from the developer's own site (tested with Wolf 0.1.9),
then:

```bash
./wolf-home.sh install ~/Downloads/wolf-launcher.apk
```

```bash
./wolf-home.sh set
```

```bash
./wolf-home.sh status
```

On Fire OS 6.7, Amazon's home starter (`com.amazon.firehomestarter`) can grab HOME back. Hiding
it and disabling the stock launcher's HOME activity needs **root once**
([boot-actions.example.sh](boot-actions.example.sh), run through `auto-root.sh` below). Package
state persists, so afterwards Wolf stays home with no root at all, and the same run hides
Amazon's OTA updater.

Hide the tiles you don't want inside Wolf: **MENU > Launcher Settings > Hidden Apps**. Focus a
row with the D-pad and press OK to toggle it (tapping only focuses).

> **Never open Amazon's top-level Settings (`android.settings.SETTINGS`) with Wolf as home.**
> Wolf and Amazon's settings stub then bounce HOME and SETTINGS about ten times a second. To
> break the loop:
>
> ```bash
> ./wolf-home.sh unstick
> ```
>
> Open individual settings sections instead (Network, Bluetooth, Applications, My Fire TV),
> which is what the [Bluetooth button app](bt-button/) does.

## 3. Temporary root, re-run after every boot (optional)

Fire OS 6.7.1.1 on a locked stick has no permanent root. The known route is a kernel exploit
that grants **one uid-0 script run per boot**, with **one attempt per boot**, and nothing survives
a reboot. `auto-root.sh` watches the stick over adb from your computer and re-runs the exploit
after each new boot.

**The exploit is not included.** Stage your own build on the TV as
`/data/local/tmp/mantis/ghostlock_root` with its `mantis.conf` profile before using this.

```bash
export ADB_SERIAL=<fire-tv-ip>:5555
```

```bash
./auto-root.sh status
```

```bash
./auto-root.sh oneshot
```

| Command | What it does |
|---|---|
| `status` | device, boot id, HOME resolver, last result |
| `oneshot [--force]` | one attempt for the current boot (`--force`: even if it booted a while ago) |
| `watch` | stay resident and root after every reboot |
| `install` / `uninstall` | a macOS launchd agent that runs `watch` (label `local.firetv-autoroot`) |

Whatever you need done as root goes in `/data/local/tmp/mantis/boot-actions.sh` on the TV; it
must print `ROOT_ACTIONS=PASS` at the end. Start from
[boot-actions.example.sh](boot-actions.example.sh).

Limits:

- If the exploit misses (`holding reclaim`), the TV must reboot again. The watcher never
  reboots the TV on its own.
- The watcher needs your computer awake and on the same network.
- If the only thing you need root for is the one-time Wolf/OTA change above, run `oneshot` once
  and don't install the agent: a resident watcher costs CPU on the stick at every boot.

**Undo the root changes** (needs one more root run): put these in `boot-actions.sh` instead.

```sh
pm enable com.amazon.tv.launcher/.ui.HomeActivity_vNext
pm unhide --user 0 com.amazon.firehomestarter
pm unhide --user 0 com.amazon.device.software.ota
pm unhide --user 0 com.amazon.device.software.ota.override
pm unhide --user 0 com.amazon.tv.forcedotaupdater.v2
echo ROOT_ACTIONS=PASS
```

## 4. Bluetooth headphones button

A small app that adds a **Bluetooth** tile to Wolf: connect, disconnect and pair headphones
with the remote, plus shortcuts to the settings sections apps may open. See
[bt-button/README.md](bt-button/README.md).

```bash
cd bt-button && FIRETV=<fire-tv-ip>:5555 ./build.sh install
```

## Driving a Fire TV from scripts safely

- Check focus before every select. `adb shell uiautomator dump` and look for `focused="true"`.
  The settings screens contain **Restart** and **Reset to Factory Defaults**, so never send blind
  `DPAD_CENTER` presses.
- Don't clear logcat while debugging someone else's session; read it instead.
