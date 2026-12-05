#!/bin/sh
# Run SquirrelSoft's native sqgui demo on a scratch SQFS disk.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
demo=${1:?usage: sh tools/smoke-sqgui-demo.sh SQUIRRELSOFT_DEMO [OS_IMAGE]}
image=${2:-"$root/build/os.img"}
work=$(mktemp -d)
trap 'rm -rf "$work"' 0
disk=$work/sqgui.img
python3 "$root/tools/sqfs.py" "$disk" format 1024 >/dev/null
python3 "$root/tools/sqfs.py" "$disk" put "$demo" sqguidemo >/dev/null
screen=$(python3 "$root/tools/qemu_screen.py" --disk "$disk" "$image" \
    'run sqguidemo' '<ret>' '<pause>' '<pause>' '<pause>' '<pause>' '<pause>' \
    '<spc>' '<pause>' '<alt-f4>' '<wait-text:sqgui: PASS>')
printf '%s\n' "$screen"
printf '%s\n' "$screen" | grep -Fxq 'sqgui: PASS'
