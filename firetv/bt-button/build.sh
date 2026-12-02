#!/bin/bash
# Build the Fire TV Bluetooth button APK without Gradle: aapt2 + javac + d8 + apksigner.
#   ./build.sh            -> build/BluetoothButton.apk
#   ./build.sh install    -> also install on the Fire TV (FIRETV=<fire-tv-ip>:5555)
set -euo pipefail
cd "$(dirname "$0")"

SDK=${ANDROID_SDK:-/opt/homebrew/share/android-commandlinetools}
BT=$(ls -d "$SDK"/build-tools/* | sort -V | tail -1)
PLATFORM=$SDK/platforms/android-30/android.jar
VERSION_CODE=${VERSION_CODE:-1}
VERSION_NAME=${VERSION_NAME:-1.0}

rm -rf build && mkdir -p build/classes build/dex
java tools/MakeArt.java res
"$BT/aapt2" compile --dir res -o build/res.zip
"$BT/aapt2" link -o build/base.apk -I "$PLATFORM" --manifest AndroidManifest.xml \
  --min-sdk-version 22 --target-sdk-version 22 \
  --version-code "$VERSION_CODE" --version-name "$VERSION_NAME" build/res.zip
javac -nowarn -Xlint:-options -source 8 -target 8 -bootclasspath "$PLATFORM" -d build/classes $(find src -name '*.java')
"$BT/d8" --min-api 22 --lib "$PLATFORM" --output build/dex $(find build/classes -name '*.class')
cp build/base.apk build/unsigned.apk
(cd build/dex && zip -q -j ../unsigned.apk classes.dex)
"$BT/zipalign" -p -f 4 build/unsigned.apk build/aligned.apk
# The standard Android debug key: fine for a sideloaded app; updates must use the same key.
"$BT/apksigner" sign --ks "$HOME/.android/debug.keystore" --ks-pass pass:android --key-pass pass:android \
  --ks-key-alias androiddebugkey --out build/BluetoothButton.apk build/aligned.apk
echo "built build/BluetoothButton.apk"

if [[ "${1:-}" == install ]]; then
  FIRETV=${FIRETV:?set FIRETV=<fire-tv-ip>:5555}
  adb -s "$FIRETV" install -r build/BluetoothButton.apk
fi
