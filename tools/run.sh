#!/bin/sh
# Starts Squirrel-OS/2 in QEMU with the data disk (0.9.3).
#   tools/run.sh            boot from build/os.img
#   tools/run.sh --lm64     boot from build/os-lm64.img under x86-64 QEMU
#   tools/run.sh --floppy   boot from build/floppy.img
#   tools/run.sh --uefi     boot build/uefi.img with 64-bit UEFI firmware (OVMF_FD,
#                           default /usr/share/ovmf/OVMF.fd; or a SquirrelBIOS
#                           x86_64-uefi .fd, which reads the ESP from virtio only)
# Run tools/build.sh first. Extra arguments go to QEMU (e.g. -m 16).
root=$(cd "$(dirname "$0")/.." && pwd) || exit 1
out=$root/build
case ${1-} in
    --floppy|--lm64|--uefi) mode=$1; shift ;;
    *) mode=--standard ;;
esac
set -- -drive "format=raw,file=$out/data.img,index=1,media=disk" "$@"
qemu=qemu-system-i386
case $mode in
    --floppy)
        set -- -drive "format=raw,file=$out/floppy.img,if=floppy" -boot a "$@" ;;
    --lm64)
        qemu=qemu-system-x86_64
        set -- -drive "format=raw,file=$out/os-lm64.img,index=0,media=disk" "$@" ;;
    --uefi)
        qemu=qemu-system-x86_64
        set -- -bios "${OVMF_FD:-/usr/share/ovmf/OVMF.fd}" \
            -drive "if=none,id=esp,format=raw,file=$out/uefi.img" \
            -device virtio-blk-pci,drive=esp "$@" ;;
    --standard)
        set -- -drive "format=raw,file=$out/os.img,index=0,media=disk" "$@" ;;
esac
exec "$qemu" "$@"
