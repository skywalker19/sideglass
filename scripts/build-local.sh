#!/bin/sh
set -eu

cd "$(dirname "$0")/.."
variant=release
default_destination=.build/晨页.app
if [ "${1:-}" = "--debug" ]; then
    variant=debug
    default_destination=.build/晨页-Debug.app
    shift
fi
destination=${1:-$default_destination}
if [ "$#" -gt 0 ]; then shift; fi

swift build -c release -Xswiftc -gnone -Xswiftc -file-prefix-map -Xswiftc "$PWD=." "$@"
binary_dir=$(swift build -c release --show-bin-path "$@")
iconset="$binary_dir/Sideglass.iconset"
iconfile="$binary_dir/Sideglass.icns"
swift -module-cache-path "$binary_dir/AppIconModuleCache" Packaging/MakeAppIcon.swift "$iconset" "$iconfile"

mkdir -p "$(dirname "$destination")"
mkdir "$destination"
mkdir -p "$destination/Contents/MacOS" "$destination/Contents/Resources"
install -m 755 "$binary_dir/Sideglass" "$destination/Contents/MacOS/Sideglass"
cp Packaging/Info.plist "$destination/Contents/Info.plist"
if [ "$variant" = debug ]; then
    plist="$destination/Contents/Info.plist"
    plutil -replace CFBundleName -string "晨页 Debug" "$plist"
    plutil -replace CFBundleDisplayName -string "晨页 Debug" "$plist"
    plutil -replace CFBundleIdentifier -string org.sideglass.debug "$plist"
    plutil -insert SideglassHandDiagnostics -bool true "$plist"
fi
install -m 644 "$iconfile" "$destination/Contents/Resources/Sideglass.icns"
install -m 644 Sources/Sideglass/Resources/ChenyeBrand-Regular.ttf \
    Sources/Sideglass/Resources/OFL-ZCOOL-XiaoWei.txt "$destination/Contents/Resources"
strip -S "$destination/Contents/MacOS/Sideglass"
codesign --force --sign - --entitlements Packaging/Camera.entitlements "$destination"
codesign --verify --strict "$destination"
