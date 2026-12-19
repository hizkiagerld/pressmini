#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"
app_path="$PWD/build/PressMini PDF.app"
module_cache="$PWD/build/module-cache"
architecture="$(uname -m)"

mkdir -p "$app_path/Contents/MacOS" "$module_cache"
cp Info.plist "$app_path/Contents/Info.plist"

xcrun --sdk macosx swiftc \
    -swift-version 6 -O -target "${architecture}-apple-macos14.0" \
    -module-cache-path "$module_cache" -module-name PressMiniPDF \
    Sources/*.swift -o "$app_path/Contents/MacOS/PressMiniPDF"

codesign --force --sign - "$app_path"
echo "$app_path"
