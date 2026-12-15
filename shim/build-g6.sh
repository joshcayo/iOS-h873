#!/bin/bash
# Build the LG G6 H873 (lucye) shim: start.S + g6.c + pstore.c + console.c, wrapped in
# a stock-style v0 boot.img by tools/mkboot-v0.sh.
# A PAYLOAD (tools/mkpayload.py, or tools/mkstub-payload.py with
# out/g6/stub.bin) is appended to the Image at _end (see g6.c).
# Usage: [WDT_SECS=120] shim/build-g6.sh STOCK_BOOT.img [PAYLOAD]   -> shim/out/g6-boot.img
# WDT_SECS: APSS watchdog bite after the jump (0 = off; see g6.c).
set -euo pipefail
stock=$(realpath "$1")
payload=${2:+$(realpath "$2")}
cd "$(dirname "$0")"
X=aarch64-linux-gnu-
command -v ${X}gcc >/dev/null || X=aarch64-elf-	# macOS Homebrew
CFLAGS="-O2 -ffreestanding -nostdlib -fno-pic -mgeneral-regs-only -mstrict-align -fno-stack-protector -Wall -Wextra -DG6 -DWDT_SECS=${WDT_SECS:-120}"
mkdir -p out/g6
for f in start.S g6.c pstore.c console.c fdt.c loader.c; do
	${X}gcc $CFLAGS -c $f -o out/g6/${f%.*}.o
done
# No relocation pass at runtime: only start.o's image_size may be absolute.
abs=$(${X}readelf -r out/g6/g6.o out/g6/pstore.o out/g6/console.o out/g6/fdt.o out/g6/loader.o | grep -c ABS64 || true)
[ "$abs" = 0 ] || { echo "error: $abs absolute relocations in C objects" >&2; exit 1; }
${X}gcc $CFLAGS -static -T shim.ld -Wl,--build-id=none -Wl,--no-warn-rwx-segments -Wl,-N \
	out/g6/start.o out/g6/g6.o out/g6/pstore.o out/g6/console.o out/g6/fdt.o out/g6/loader.o -o out/g6/shim.elf
${X}objcopy -O binary out/g6/shim.elf out/g6/Image
size=$(${X}nm out/g6/shim.elf | awk '$3=="_end"{print $1}')
truncate -s $((16#$size)) out/g6/Image
[ -z "$payload" ] || cat "$payload" >> out/g6/Image
../tools/mkboot-v0.sh "$stock" out/g6/Image out/g6-boot.img
# Loader test "kernel" (shim/stub.c), same link rules.
${X}gcc $CFLAGS -c stub.c -o out/g6/stub.o
${X}gcc $CFLAGS -static -T shim.ld -Wl,--build-id=none -Wl,--no-warn-rwx-segments -Wl,-N \
	out/g6/stub.o out/g6/pstore.o -o out/g6/stub.elf
${X}objcopy -O binary out/g6/stub.elf out/g6/stub.bin
size=$(${X}nm out/g6/stub.elf | awk '$3=="_end"{print $1}')
truncate -s $((16#$size)) out/g6/stub.bin