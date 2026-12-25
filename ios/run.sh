#!/bin/sh
# Builds the app, installs it and opens it.
#   ios/run.sh ["iPhone 17"]       on a simulator
#   ios/run.sh --device ["name"]   on a real iPhone (default: the one on the cable)
set -eu
cd "$(dirname "$0")/.."
id=com.example.helloblood
if [ "${1:-}" = --device ]; then
    device=${2:-}
    sdk=iphoneos blood_target=ios-arm64 triple=arm64-apple-ios17.4 out=build/device
else
    device=${1:-iPhone 17}
    sdk=iphonesimulator blood_target=ios-sim-arm64 triple=arm64-apple-ios17.4-simulator out=build
fi
app=$out/TooD.app
mkdir -p "$app"
if [ $sdk = iphoneos ]; then
    # Finds the phone, and a development profile that covers it and this app id.
    python3 ios/signing.py "$id" "$out" "$device"
    . "$out/signing.env"
fi

ui=$(blood pkg info ui | sed -n 's/^ *cached: //p')
cc="xcrun --sdk $sdk clang -target $triple -O2 -fobjc-arc -std=gnu2x"

# The renderer only changes with the ui package, so its object is kept, named by package hash.
metal=$out/metal-$(basename "$ui").o
metal_pid=
if [ ! -f "$metal" ]; then
    { $cc -I "$ui/mac" -I "$ui" -c "$ui/mac/metal_mac.m" -o "$metal.tmp" && mv "$metal.tmp" "$metal"; } &
    metal_pid=$!
fi

blood build tood_app --release --emit staticlib --target $blood_target \
    --emit-header "$out/BloodApp.h" -o "$out/libapp.a"
[ -z "$metal_pid" ] || wait "$metal_pid"

$cc -I "$out" -I "$ui/ios" -I "$ui/mac" -I "$ui" \
    ios/main.m "$ui/ios/BloodViewController.m" "$metal" "$out/libapp.a" \
    -framework UIKit -framework UserNotifications -framework BackgroundTasks -framework Metal -framework QuartzCore -framework CoreText -framework CoreGraphics \
    -framework CoreVideo -framework IOSurface -framework ImageIO -framework UniformTypeIdentifiers -framework Foundation \
    -o "$app/TooD"
cp ios/Info.plist ios/Icon60@2x.png ios/Icon60@3x.png "$app/"

if [ $sdk = iphoneos ]; then
    cp "$profile" "$app/embedded.mobileprovision"
    codesign --force --sign "$identity" --entitlements "$out/entitlements.plist" "$app"
    xcrun devicectl device install app --device "$udid" "$app"
    xcrun devicectl device process launch --terminate-existing --device "$udid" "$id"
    exit
fi

codesign --force --sign - "$app"
xcrun simctl boot "$device" 2>/dev/null || true
dev=$(xcode-select -p)
open "$dev/Applications/Simulator.app" 2>/dev/null || open "$dev/../Applications/DeviceHub.app"
xcrun simctl bootstatus "$device" >/dev/null
xcrun simctl install "$device" "$app"
xcrun simctl launch --terminate-running-process "$device" "$id"
