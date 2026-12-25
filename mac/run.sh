#!/bin/sh
# Builds TooD.app for this Mac and opens it.
#   mac/run.sh             from build/mac
#   mac/run.sh --install   from /Applications
set -eu
cd "$(dirname "$0")/.."
out=$PWD/build/mac
app=$out/TooD.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
(cd mac && blood build -o "$app/Contents/MacOS/TooD")
cp mac/Info.plist "$app/Contents/Info.plist"

if [ ! -f "$out/TooD.icns" ] || [ art/icon.py -nt "$out/TooD.icns" ]; then
    set_=$out/TooD.iconset
    mkdir -p "$set_"
    python3 art/icon.py 1024 "$set_/icon_512x512@2x.png" mac
    for n in 16 32 128 256 512; do
        sips -z $n $n "$set_/icon_512x512@2x.png" --out "$set_/icon_${n}x$n.png" > /dev/null
        [ $n = 512 ] || sips -z $((n * 2)) $((n * 2)) "$set_/icon_512x512@2x.png" --out "$set_/icon_${n}x$n@2x.png" > /dev/null
    done
    iconutil -c icns "$set_" -o "$out/TooD.icns"
fi
cp "$out/TooD.icns" "$app/Contents/Resources/TooD.icns"

# A development certificate keeps the permission for notifications between builds; without one, sign for this Mac only.
identity=$(security find-identity -v -p codesigning | sed -n 's/.*) \([0-9A-F]*\) "Apple Development.*/\1/p' | head -1)
codesign --force --options runtime --sign "${identity:--}" "$app"

if [ "${1:-}" = --install ]; then
# Every change is saved at once, so ending a running copy loses nothing.
    pkill -f '^/Applications/TooD.app/Contents/MacOS/TooD' || true
    sleep 1
    rm -rf /Applications/TooD.app
    ditto "$app" /Applications/TooD.app
    app=/Applications/TooD.app
fi
[ "${1:-}" = --build ] || open "$app"
echo "$app"
