#!/bin/bash
# G6 machine config for darwin-xnu-build
export MACHINE_CONFIG=G6
export MACHINE_SWEET=1
export ARCH_CONFIGS="arm64"
export KERNEL_CONFIGS="${KERNEL_CONFIG:-DEVELOPMENT}"

# G6 kernel is plain arm64 (not arm64e)
export ARCHS="arm64"
export VALID_ARCHS="arm64"
export KERNEL_ARCHS="arm64"

# Apply all G6 patches (0184-0202)
for p in $(ls 01[8-9][0-9]-sweet-g6-*.patch 02[0-9][0-9]-sweet-g6-*.patch 2>/dev/null | sort -V); do
  echo "Applying $p"
  git apply --check "$p" && git apply "$p" || { echo "Failed to apply $p"; exit 1; }
done