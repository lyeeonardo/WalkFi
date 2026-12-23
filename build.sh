#!/bin/bash
# Compile a self-contained universal .app. iPerf3 and Python are optional runtimes.
set -euo pipefail
cd "$(dirname "$0")"
out="$PWD/build"
mkdir -p "$out"
scratch=$(mktemp -d "${TMPDIR:-/private/tmp}/WalkFi.XXXXXXXX")
cleanup() {
    if [[ -d "$scratch" && ! -L "$scratch" && "$scratch" == */WalkFi.???????? ]]; then
        rm -rf -- "$scratch"
    fi
}
trap cleanup EXIT
app="$scratch/WalkFi.app"
resources="$app/Contents/Resources"
mkdir -p "$resources" "$app/Contents/MacOS" "$scratch/WalkFi.iconset"
# Build and sign in a private staging directory so Finder metadata is never sealed.
export COPYFILE_DISABLE=1
swiftc -parse-as-library -module-cache-path "$out/cache" Tests/Icon.swift -o "$scratch/Icon"
"$scratch/Icon" "$scratch/WalkFi.iconset" "$resources/WalkFi.icns"
cp Resources/Info.plist "$app/Contents/"
cp LICENSE Resources/lan_test.py "$resources/"
cp -R Resources/*.lproj "$resources/"
plutil -lint "$app/Contents/Info.plist" "$resources"/*.lproj/InfoPlist.strings
for arch in arm64 x86_64; do
    echo "Compiling $arch"
    swiftc -swift-version 5 -target "$arch-apple-macosx13.0" -module-cache-path "$out/cache" \
        -file-prefix-map "$PWD"=. -debug-prefix-map "$PWD"=. \
        -O -whole-module-optimization Sources/*.swift -o "$scratch/WalkFi-$arch"
done
binary="$app/Contents/MacOS/WalkFi"
xcrun lipo -create "$scratch/WalkFi-arm64" "$scratch/WalkFi-x86_64" -output "$binary"
xcrun lipo "$binary" -verify_arch arm64 x86_64
codesign --force --sign - --identifier io.github.lyeeonardo.WalkFi "$app"
codesign --verify --deep --strict --all-architectures --verbose=2 "$app"
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Resources/Info.plist)
name="WalkFi-$version-macOS-universal.zip"
ditto -c -k --norsrc --noextattr --keepParent "$app" "$scratch/$name"
ditto -x -k "$scratch/$name" "$scratch/check"
codesign --verify --deep --strict --all-architectures "$scratch/check/WalkFi.app"
mv "$scratch/$name" "$out/$name"
(cd "$out" && shasum -a 256 "$name" > "$name.sha256")
echo "Built and verified $out/$name"
