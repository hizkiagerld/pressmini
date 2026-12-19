#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"
app_path="$PWD/build/PressMini PDF.app"
module_cache="$PWD/build/module-cache"
architecture="$(uname -m)"
engine_path="$app_path/Contents/Resources/Engine"
python_command="${PRESSMINI_PYTHON:-python3}"

mkdir -p "$app_path/Contents/MacOS" "$module_cache" "$engine_path"
cp Info.plist "$app_path/Contents/Info.plist"
cp Engine/compress_pdf.py "$engine_path/compress_pdf.py"
"$python_command" -B Engine/bundle_runtime.py "$engine_path/Python"
"$engine_path/Python/bin/python3" -I -B -c 'import PIL.Image, pypdf'

xcrun --sdk macosx swiftc \
    -swift-version 6 -O -target "${architecture}-apple-macos14.0" \
    -module-cache-path "$module_cache" -module-name PressMiniPDF \
    Sources/*.swift -o "$app_path/Contents/MacOS/PressMiniPDF"

codesign --force --deep --sign - "$app_path"
echo "$app_path"
