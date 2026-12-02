# Fire TV Bluetooth button

A small sideloaded app that shows up as a **Bluetooth** tile in your launcher (made for Wolf
Launcher) and opens a remote-friendly screen with:

- **Connect / Disconnect <headphones>**: connects or disconnects your paired headphones.
  - It never turns the Bluetooth radio off, because the Fire TV remote uses Bluetooth and would stop working.
- **Pair headphones**: searches for nearby devices and pairs the one you choose. Put the headphones in pairing mode first.
- **Bluetooth settings**: opens the Fire TV's own Bluetooth screen ("Controllers & Bluetooth Devices").
- **Fire TV settings**: a menu of the Fire TV settings sections that third-party apps are allowed to open:
  - Network
  - Controllers & Bluetooth devices
  - Applications
  - My Fire TV (restart, developer options, about)
  - Search all settings

## Why it never opens the top-level Settings

The Fire TV's top-level Settings menu belongs to Amazon's home screen. With Wolf Launcher as
home, opening it (`android.settings.SETTINGS`) makes Wolf and Settings bounce the screen back
and forth about ten times a second until Wolf is force-stopped (`../wolf-home.sh unstick`).

Some sections need a permission only Amazon's own apps have
(`com.amazon.tv.permission.LAUNCHER_SETTINGS`): Display & Sounds, Preferences, Accessibility
and My Account.

Settings screens are started without an action and in a fresh task (`NEW_TASK | CLEAR_TASK`):

- Applications closes immediately if it's started with `ACTION_MAIN`.
- In a fresh task, Back always returns to this app.

## Auto-connect

The app marks the headphones as "auto-connect" (A2DP priority) with Android, and also
reconnects them:

- after the Fire TV boots,
- when Bluetooth turns on,
- when the headphones link up after you switch them on,
- right after they finish pairing.

Most headphones reconnect to the last device they used. Once they're paired with the Fire TV
(and unpaired from the TV itself), they should come straight back to the Fire TV.

## Build and install

No Gradle: the build is `aapt2` + `javac` + `d8` + `apksigner`.

```bash
./build.sh
```

```bash
FIRETV=<fire-tv-ip>:5555 ./build.sh install
```

You need the Android SDK command-line tools (with a `build-tools` version and
`platforms/android-30`), a JDK and `adb`. Point `ANDROID_SDK` at the SDK if it isn't at the
Homebrew default. The APK is signed with your local `~/.android/debug.keystore`, and later
updates must use the same key.

## adb control (for testing)

```bash
adb shell am broadcast -n com.firetv.btbutton/.ControlReceiver -a com.firetv.btbutton.STATUS
```

Other actions:

- `com.firetv.btbutton.CONNECT`
- `com.firetv.btbutton.DISCONNECT`
- `com.firetv.btbutton.SCAN`
- `com.firetv.btbutton.PAIR`, with `--es address AA:BB:CC:DD:EE:FF`

Results go to logcat under the tag `BtButton`:

```bash
adb logcat -s BtButton
```
