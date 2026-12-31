#!/bin/zsh
# Compile the same generated sources as the installer without installing an app,
# creating license keys, or accessing the keychain.
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$(mktemp -d "${TMPDIR:-/tmp}/iphone-call-export-check.XXXXXX")"
trap 'rm -rf "$BUILD_DIR"' EXIT
export CLANG_MODULE_CACHE_PATH="$BUILD_DIR/module-cache"
xcrun swiftc --version
xcrun --sdk macosx --show-sdk-path
xcrun swiftc -parse-as-library \
  "$ROOT_DIR/macos/CallTimestampParser.swift" "$ROOT_DIR/tests/CallTimestampParserTests.swift" \
  -o "$BUILD_DIR/chronology-tests"
"$BUILD_DIR/chronology-tests"
python3 "$ROOT_DIR/scripts/prepare-macos-source.py" \
  "$ROOT_DIR/macos/IPhoneCallExportApp.swift" "$BUILD_DIR/App.swift"
xcrun swiftc -parse-as-library -O \
  -target "$(uname -m)-apple-macosx13.0" \
  -framework SwiftUI -framework AppKit -framework CryptoKit -framework Security \
  "$BUILD_DIR/App.swift" "$ROOT_DIR/macos/CommercialShell.swift" \
  "$ROOT_DIR/macos/CallTimestampParser.swift" \
  -o "$BUILD_DIR/iPhone Call Export"
echo "✓ macOS build check passed (deployment target: macOS 13.0)"
