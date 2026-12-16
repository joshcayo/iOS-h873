#!/bin/bash
# Local XNU build for LG G6 (macOS with Xcode 15)
# Usage: ./tools/xnu-build-local.sh [DEVELOPMENT|RELEASE|DEBUG] [clean]

set -euo pipefail

KERNEL_CONFIG=${1:-DEVELOPMENT}
CLEAN=${2:-}
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
XNU_DIR="$ROOT_DIR/xnu"
BUILD_DIR="$ROOT_DIR/build/xnu-g6"
SDK_PATH=$(xcrun --sdk macosx --show-sdk-path)
XCODE_PATH=$(xcode-select -p)

echo "=== XNU G6 Local Build ==="
echo "ROOT_DIR: $ROOT_DIR"
echo "XNU_DIR: $XNU_DIR"
echo "BUILD_DIR: $BUILD_DIR"
echo "KERNEL_CONFIG: $KERNEL_CONFIG"
echo "SDK: $SDK_PATH"
echo "XCODE: $XCODE_PATH"

# Verify Xcode 15
XCODE_VER=$(xcodebuild -version | head -1)
if [[ ! "$XCODE_VER" =~ 15\. ]]; then
  echo "WARNING: Xcode 15 required, found: $XCODE_VER"
fi

# Find iig and libclang.dylib
IIG=$(find "$XCODE_PATH" -name iig -type f 2>/dev/null | head -1)
LIBCLANG=$(find "$XCODE_PATH" -name libclang.dylib -type f 2>/dev/null | head -1)

if [ -z "$IIG" ] || [ -z "$LIBCLANG" ]; then
  echo "ERROR: iig or libclang.dylib not found in Xcode"
  echo "Install Xcode 15 command line tools: xcode-select --install"
  exit 1
fi

echo "IIG: $IIG"
echo "libclang.dylib: $LIBCLANG"

# Clean if requested
if [ "$CLEAN" = "clean" ]; then
  echo "Cleaning build directory..."
  rm -rf "$BUILD_DIR"
fi

mkdir -p "$BUILD_DIR"
cd "$BUILD_DIR"

# Clone darwin-xnu-build if not present
if [ ! -d "dxb" ]; then
  git clone --depth 1 --branch main https://github.com/blacktop/darwin-xnu-build.git dxb
  cd dxb
  git checkout 663906528d1cd5ea8fde7de6f16de73db9511549
  cd ..
fi

# Copy patches
echo "Copying patches..."
rm -rf dxb/patches
mkdir -p dxb/patches
cp "$XNU_DIR/patches"/*.patch dxb/patches/
cp "$XNU_DIR/patches"/*.sh dxb/patches/ 2>/dev/null || true

# Create G6 machine config
cat > dxb/patches/G6-config.sh << 'EOF'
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

# Apply all 0100-0118 G6 patches
for p in $(ls ../../patches/01[0-1][0-8]-sweet-g6-*.patch 2>/dev/null | sort -V); do
  echo "Applying $p"
  git apply --check "$p" && git apply "$p" || { echo "Failed to apply $p"; exit 1; }
done
EOF
chmod +x dxb/patches/G6-config.sh

# Patch build.sh
cd dxb
echo "Patching build.sh..."

# 1. Add arm64 to valid archs
sed -i '' 's/ARCHS="x86_64 arm64e" VALID_ARCHS="x86_64 arm64e"/ARCHS="x86_64 arm64 arm64e" VALID_ARCHS="x86_64 arm64 arm64e"/' build.sh

# 2. Use local IIG
sed -i '' "s|make |make IIG=\"$IIG\" |g" build.sh

# 3. Source G6 config before build
sed -i '' '/^main()$/a\
if [ -f patches/G6-config.sh ]; then\
  echo "Sourcing G6 config..."\
  . patches/G6-config.sh\
fi' build.sh

# 4. Fix MACOS_VERSION default
sed -i '' 's/MACOS_VERSION=${1:-13.5}/MACOS_VERSION=${MACOS_VERSION:-13.5}/' build.sh

# Verify
echo "=== Verifying build.sh patches ==="
grep 'VALID_ARCHS="x86_64 arm64 arm64e"' build.sh || echo "WARNING: VALID_ARCHS patch failed"
grep 'IIG=' build.sh | head -2
grep -A2 'Sourcing G6 config' build.sh || echo "WARNING: G6 config source patch failed"

cd ..

# Build
echo "=== Starting build ==="
cd dxb
MACOS_VERSION=13.5 \
KERNEL_CONFIG=$KERNEL_CONFIG \
MACHINE_CONFIG=G6 \
MAKEFLAGS="-j$(sysctl -n hw.ncpu)" \
IIG="$IIG" \
bash build.sh

# Collect results
echo "=== Build complete ==="
mkdir -p ../out
cp -R fakeroot/System/Library/Kernels/. ../out/ 2>/dev/null || true
ls -la ../out/
(cd ../out && shasum -a 256 kernel.* > SHA256SUMS) 2>/dev/null || true

echo "Kernel binaries in: $BUILD_DIR/out/"