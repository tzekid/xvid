#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
pin=$(cat .zigversion)
zig=${ZIG:-"$PWD/.tools/zig-$pin/zig"}
if [ ! -x "$zig" ]; then zig=$(command -v zig); fi
if [ "$("$zig" version)" != "$pin" ]; then echo "Use the Zig revision in .zigversion (set ZIG to its executable)." >&2; exit 1; fi
mkdir -p ios/build/device ios/build/simulator
"$zig" build-lib src/native.zig -target aarch64-ios.17.0 -O ReleaseSafe -femit-bin=ios/build/device/libXvidCore.a
"$zig" build-lib src/native.zig -target aarch64-ios.17.0-simulator -O ReleaseSafe -femit-bin=ios/build/simulator/libXvidCore.a
rm -rf ios/build/XvidCore.xcframework
xcodebuild -create-xcframework -library ios/build/device/libXvidCore.a -headers ios/Core/include -library ios/build/simulator/libXvidCore.a -headers ios/Core/include -output ios/build/XvidCore.xcframework
