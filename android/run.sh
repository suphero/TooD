#!/bin/sh
# Builds the APK, installs it on the connected Android device or emulator, and opens it.
set -eu
cd "$(dirname "$0")/.."
sdk=${ANDROID_HOME:-$HOME/Library/Android/sdk}
tools=$(ls -d "$sdk"/build-tools/* | sort -V | tail -1)
ANDROID_NDK_HOME=${ANDROID_NDK_HOME:-$(ls -d "$sdk"/ndk/* | sort -V | tail -1)}
export ANDROID_NDK_HOME
jar=$sdk/platforms/android-36/android.jar
adb=$sdk/platform-tools/adb
out=build/android
mkdir -p "$out/apk/lib/arm64-v8a" "$out/classes"

# The C host and Java view come from the pinned packages.
ui=$(cd android && blood pkg info ui | sed -n 's/^ *cached: //p')
host=$(cd android && blood pkg info ui.android | sed -n 's/^ *cached: //p')
native=android/native
if [ "$(cat $native/.from 2>/dev/null)" != "$host" ]; then
    mkdir -p $native/android $native/mac
    cp -R "$host/host" "$host/AndroidApp.h" $native/android/
    cp "$ui"/ui_host_abi.h "$ui"/ui_host_abi_gen.h "$ui"/ui_clips.h "$ui"/ui_icons.h $native/
    cp "$ui/mac/ui_types.h" $native/mac/
    chmod -R u+w $native
    echo "$host" > $native/.from
fi

{
    javac -nowarn --release 17 -cp "$jar" -d "$out/classes" android/java/*.java "$host"/java/org/bloodlang/ui/*.java
    "$tools/d8" --release --min-api 28 --lib "$jar" --output "$out/apk" $(find "$out/classes" -name '*.class')
} &
java_pid=$!
blood build tood_android --release --emit cdylib --target android-arm64 -o "$out/apk/lib/arm64-v8a/libapp.so"
wait $java_pid

"$tools/aapt2" compile --dir android/res -o "$out/res.zip"
"$tools/aapt2" link --manifest android/AndroidManifest.xml -I "$jar" -o "$out/base.apk" "$out/res.zip"
(cd "$out/apk" && zip -q -0 -X ../base.apk classes.dex lib/arm64-v8a/libapp.so)
"$tools/zipalign" -f -P 16 4 "$out/base.apk" "$out/TooD.apk"
key=$HOME/.android/debug.keystore
[ -f "$key" ] || keytool -genkeypair -keystore "$key" -storepass android -keypass android -alias androiddebugkey \
    -keyalg RSA -validity 10000 -dname "CN=Android Debug"
"$tools/apksigner" sign --ks "$key" --ks-pass pass:android "$out/TooD.apk"
echo "built $out/TooD.apk"

if ! "$adb" get-state >/dev/null 2>&1; then
    echo "No Android device. Start one with: $sdk/emulator/emulator -avd NAME   (names: emulator -list-avds)" >&2
    exit 1
fi
"$adb" install -r "$out/TooD.apk"
"$adb" shell am start -n com.example.helloblood/.MainActivity
