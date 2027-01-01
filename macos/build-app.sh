#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
app_path="$PWD/build/PressMini PDF.app"
module_cache="$PWD/build/module-cache"
architecture="$(uname -m)"
engine_path="$app_path/Contents/Resources/Engine"
action_path="$app_path/Contents/PlugIns/PressMiniFinderAction.appex"
worker_path="$app_path/Contents/Helpers/PressMini Finder Worker.app"
python_command="${PRESSMINI_PYTHON:-python3}"

mkdir -p "$app_path/Contents/MacOS" "$module_cache" "$engine_path" \
    "$action_path/Contents/MacOS" "$worker_path/Contents/MacOS"
cp macos/Info.plist "$app_path/Contents/Info.plist"
cp macos/FinderAction/Info.plist "$action_path/Contents/Info.plist"
cp macos/FinderAction/WorkerInfo.plist "$worker_path/Contents/Info.plist"
cp Engine/compress_pdf.py "$engine_path/compress_pdf.py"
cp Engine/compress_png.py "$engine_path/compress_png.py"
"$python_command" -B Engine/bundle_runtime.py "$engine_path/Python"
"$engine_path/Python/bin/python3" -I -B -c 'import PIL.Image, pypdf'

xcrun --sdk macosx swiftc \
    -swift-version 6 -O -target "${architecture}-apple-macos14.0" \
    -module-cache-path "$module_cache" -module-name PressMiniPDF \
    macos/Sources/App/*.swift macos/Sources/Models/*.swift macos/Sources/ViewModels/*.swift \
    macos/Sources/Views/*.swift macos/Sources/Views/Components/*.swift \
    macos/Sources/Services/*.swift macos/Sources/Services/Compressors/*.swift \
    -o "$app_path/Contents/MacOS/PressMiniPDF"

xcrun --sdk macosx swiftc \
    -swift-version 6 -O -target "${architecture}-apple-macos14.0" \
    -application-extension -parse-as-library -module-cache-path "$module_cache" \
    -module-name PressMiniFinderAction -Xlinker -e -Xlinker _NSExtensionMain \
    macos/FinderAction/ActionRequestHandler.swift macos/Sources/Services/CompressionBatch.swift macos/Sources/Models/CompressionFile.swift \
    -o "$action_path/Contents/MacOS/PressMiniFinderAction"

xcrun --sdk macosx swiftc \
    -swift-version 6 -O -target "${architecture}-apple-macos14.0" \
    -module-cache-path "$module_cache" -module-name PressMiniFinderWorker \
    macos/FinderAction/FinderWorker.swift macos/FinderAction/FinderCompression.swift \
    macos/FinderAction/FinderProgressPanel.swift \
    macos/Sources/Services/CompressionBatch.swift macos/Sources/Models/CompressionFile.swift \
    macos/Sources/Models/CompressionOutcome.swift macos/Sources/Services/FileStorageService.swift \
    macos/Sources/Services/CompressionEngine.swift macos/Sources/Services/CompressionService.swift \
    macos/Sources/Services/Compressors/*.swift \
    -o "$worker_path/Contents/MacOS/PressMiniFinderWorker"

codesign --force --sign - --entitlements macos/FinderAction/FinderAction.entitlements "$action_path"
codesign --force --sign - "$worker_path"
codesign --force --sign - "$app_path"
echo "$app_path"
