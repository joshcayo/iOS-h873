#!/bin/bash
# Extract iig and libclang.dylib from local Xcode 15 for CI
# Run this ON YOUR MAC (not in CI) after installing Xcode 15

set -euo pipefail

XCODE_PATH=$(xcode-select -p)
echo "Xcode path: $XCODE_PATH"

IIG_SRC=$(find "$XCODE_PATH" -name iig -type f 2>/dev/null | head -1)
LIBCLANG_SRC=$(find "$XCODE_PATH" -name libclang.dylib -type f 2>/dev/null | head -1)

if [ -z "$IIG_SRC" ] || [ -z "$LIBCLANG_SRC" ]; then
  echo "ERROR: Could not find iig or libclang.dylib in Xcode"
  echo "Make sure Xcode 15 is installed and selected: sudo xcode-select -s /Applications/Xcode_15.app/Contents/Developer"
  exit 1
fi

echo "Found iig: $IIG_SRC"
echo "Found libclang.dylib: $LIBCLANG_SRC"

mkdir -p tools
cp "$IIG_SRC" tools/iig
cp "$LIBCLANG_SRC" tools/libclang.dylib

# Fix rpaths for CI
install_name_tool -add_rpath "@executable_path" tools/iig
install_name_tool -add_rpath "@executable_path" tools/libclang.dylib

# Codesign for CI (ad-hoc)
codesign -f -s - tools/iig tools/libclang.dylib

echo "=== Done ==="
ls -la tools/iig tools/libclang.dylib
echo ""
echo "Commit these to your repo:"
echo "  git add tools/iig tools/libclang.dylib"
echo "  git commit -m 'Add Xcode 15 iig and libclang.dylib for CI'"