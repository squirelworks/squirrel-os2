#!/bin/sh
# Compile and resolve the freestanding AMD64 payload before NASM embeds it.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
out=$1
"${KERNEL_CC:-gcc}" -m64 -O2 -ffreestanding -mno-red-zone -fno-pic -fno-pie \
    -mgeneral-regs-only -fno-stack-protector -fno-asynchronous-unwind-tables \
    -fcf-protection=none -c "$root/kernel/c/probe.c" -o "$out/kernel-c.o"
"${KERNEL_LD:-ld}" -m elf_x86_64 -static -T "$root/kernel/c/kernel.ld" \
    "$out/kernel-c.o" -o "$out/kernel-c.elf"
"${KERNEL_OBJCOPY:-objcopy}" -j .kernel_c -O binary "$out/kernel-c.elf" "$out/kernel-c.bin"
