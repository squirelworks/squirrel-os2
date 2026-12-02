#!/bin/sh
# Build the stand-alone native ELF32 smoke demo against a SquirrelSoft checkout.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
soft=$(cd "${1:?usage: sh tools/build-sqgui-demo.sh SQUIRRELSOFT_CHECKOUT [OUTPUT_DIR]}" && pwd)
out=${2:-"$root/build/sqgui-demo"}
mkdir -p "$out"
gui=$soft/libs/sqgui
demo=$root/programs/sqgui_demo

# Current Soft revisions put the host-only PPM writer alongside the draw core.
# Remove just that function and its stdio include from the generated build copy.
awk '
    /^#include <stdio.h>$/ { next }
    /^int sqg_write_ppm\(/ { ppm = 1; found = 1 }
    ppm && /^}$/ { ppm = 0; next }
    !ppm { print }
    END { if (!found || ppm) exit 1 }
' "$gui/src/sqgui_draw.c" > "$out/sqgui_draw.c"
for source in "$demo/demo.c" "$out/sqgui_draw.c"; do
    "${DEMO_CC:-gcc}" -m32 -march=i386 -std=c11 -Os -ffreestanding -fno-pic -fno-pie \
        -fno-stack-protector -fno-asynchronous-unwind-tables -ffunction-sections -fdata-sections \
        -I "$gui/include" -I "$gui/src" -c "$source" -o "$out/$(basename "$source" .c).o"
done
nasm -f elf32 "$demo/start.asm" -o "$out/start.o"
"${DEMO_LD:-ld}" -m elf_i386 -static --gc-sections -T "$demo/demo.ld" \
    "$out/start.o" "$out/demo.o" "$out/sqgui_draw.o" -o "$out/sqguidemo"
echo "built $out/sqguidemo"
