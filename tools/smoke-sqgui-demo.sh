#!/bin/sh
# Run the stand-alone demo on a scratch SQFS disk under the existing QEMU harness.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
demo=${1:-"$root/build/sqgui-demo/sqguidemo"}
image=${2:-"$root/build/os.img"}
work=$(mktemp -d)
trap 'rm -rf "$work"' 0
disk=$work/sqgui.img
python3 "$root/tools/sqfs.py" "$disk" format 1024 >/dev/null
python3 "$root/tools/sqfs.py" "$disk" put "$demo" sqguidemo >/dev/null
screen=$(python3 "$root/tools/qemu_screen.py" --disk "$disk" "$image" \
    'run sqguidemo' '<ret>' '<pause>' '<pause>' '<pause>' '<pause>' '<pause>' \
    x '<pause>' '<pause>' '<pause>' '<alt-f4>' \
    '<wait-text:sqgui-native: PASS>')
printf '%s\n' "$screen"
printf '%s\n' "$screen" | grep -q 'sqgui-native: PASS'
