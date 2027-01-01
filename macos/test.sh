#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
engine="$PWD/build/PressMini PDF.app/Contents/Resources/Engine"
if [[ ! -x "$engine/Python/bin/python3" ]]; then
    echo "Build the macOS app first (bash macos/build-app.sh)." >&2
    exit 1
fi

mkdir -p build/module-cache
compile_test() {
    xcrun --sdk macosx swiftc -swift-version 6 -module-cache-path "$PWD/build/module-cache" \
        macos/Sources/Models/*.swift macos/Sources/Services/*.swift \
        macos/Sources/Services/Compressors/*.swift macos/Sources/ViewModels/*.swift \
        macos/FinderAction/FinderCompression.swift "$@"
}

compile_test macos/Tests/CopyPermissionsTests.swift -o build/test-copy-permissions
build/test-copy-permissions
compile_test macos/Tests/CompressionSelectionTests.swift -o build/test-compression-selection
build/test-compression-selection
compile_test macos/Tests/FinderBatchTests.swift -o build/test-finder-batch
build/test-finder-batch "$engine"
compile_test macos/Tests/CompressionWorkflowTests.swift -o build/test-compression-workflow
"$engine/Python/bin/python3" -I -B macos/Tests/test_workflow.py
