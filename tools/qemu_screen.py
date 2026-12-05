#!/usr/bin/env python3
"""Boot the Squirrel-OS/2 image in headless QEMU, type keys, print the screen.

Usage: qemu_screen.py [--disk DATA_IMAGE] [--target DISK] [--nic] [--floppy|--cdrom] IMAGE [KEYS...]
Each KEYS argument is typed as text; a token like "<ret>", "<esc>",
"<backspace>" or "<up>" is sent as that single QEMU key name, and
"<pause>" waits a second before the next key (1.25 s when QEMU_BIN is
qemu-system-x86_64: LM stay thunks the timer through lm64_call32, so guest
work lags wall-clock under load), "<wait-text:NEEDLE>" / "<wait-text:NEEDLE:SEC>"
polls the VGA text buffer until NEEDLE appears or SEC seconds elapse (default
45 on x86_64, 20 on i386) — prefer this for long self-tests over stacks of
"<pause>", "<gop>" reads the text the GOP console drew (UEFI boot, printed as
"gop: <line>"), and "<gfx>" reads the text drawn in graphics mode (the 5 x 7
font of tools/font5x7.txt, in 6 x 8 cells at any pixel offset, and the
proportional faces of tools/fontp*.txt) and prints each line found as
"gfx: <text>" after the text screen.
--disk attaches DATA_IMAGE as the primary slave (the kernel's data disk).
--target attaches DISK as the secondary master (the installer's target;
always a scratch image, never a real disk).
--floppy boots IMAGE from the floppy drive instead of the first hard disk.
--cdrom boots IMAGE as a CD in the secondary master position (installer I.6).
QEMU_EXTRA in the environment adds QEMU options (e.g. QEMU_EXTRA='-cpu 486,-pse').
QEMU_BIN picks the emulator (default qemu-system-i386; qemu-system-x86_64 for
long mode and SMP, 2.8, and for 64-bit UEFI firmware), QEMU_TEXT the address the text screen is read from
(default 0xb8000; a UEFI boot keeps it in RAM at 0x1f8000, OS2-HW H.2). The 80x25 VGA text buffer is printed at the end.
"""
import os, shutil, socket, subprocess, sys, tempfile, time
from pathlib import Path

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

KEYMAP = {' ': 'spc', '\n': 'ret', '-': 'minus', '=': 'equal', '/': 'slash',
          '.': 'dot', ',': 'comma', ';': 'semicolon',
          '+': 'shift-equal', '*': 'shift-8', '%': 'shift-5', '!': 'shift-1',
          '?': 'shift-slash', '(': 'shift-9', ')': 'shift-0', ':': 'shift-semicolon', '_': 'shift-minus',
          '^': 'shift-6', '[': 'bracket_left', ']': 'bracket_right',
          '<': 'shift-comma', '>': 'shift-dot', '|': 'shift-backslash',
          '"': 'shift-apostrophe', "'": 'apostrophe', '~': 'shift-grave_accent',
          '\\': 'backslash'}   # 2.7: quoted paths, aliases (NAME~1)


def monitor(sock, cmd):
    sock.sendall((cmd + '\n').encode())
    # Keep the historic 40 ms gap. Stretching x86_64 sendkeys to 100–150 ms
    # fixed a few terminal OCR flakes but broke lm64 shard 3 (zombie-ps,
    # sh-*, bat-run, mousetest, chess/checkers) which was green at 40 ms.
    # lm64 term-input/debugger use launch-only OCR + check_all_retry instead.
    time.sleep(0.04)
    sock.setblocking(False)
    try:
        while sock.recv(4096):
            pass
        raise ConnectionError('QEMU monitor closed')
    except BlockingIOError:
        pass
    finally:
        sock.setblocking(True)


def read_text_screen(sock, dump_path, text_addr='0xb8000'):
    """Return the 80x25 VGA text buffer as one string (rows joined by newline)."""
    try:
        os.remove(dump_path)
    except FileNotFoundError:
        pass
    monitor(sock, f'pmemsave {text_addr} 4000 "{dump_path}"')
    for _ in range(50):
        if os.path.exists(dump_path) and os.path.getsize(dump_path) == 4000:
            break
        time.sleep(0.05)
    if not (os.path.exists(dump_path) and os.path.getsize(dump_path) == 4000):
        return ''
    data = open(dump_path, 'rb').read()
    lines = []
    for row in range(25):
        lines.append(data[row * 160:(row + 1) * 160:2].decode('cp437').rstrip())
    return '\n'.join(lines)


def read_ppm(path):
    """-> (width, height, bytes of RGB) of a binary PPM (QEMU screendump)."""
    data = open(path, 'rb').read()
    fields, pos = [], 0
    while len(fields) < 4:              # P6, width, height, maxval
        while data[pos:pos + 1].isspace():
            pos += 1
        if data[pos:pos + 1] == b'#':
            pos = data.index(b'\n', pos) + 1
            continue
        end = pos
        while not data[end:end + 1].isspace():
            end += 1
        fields.append(data[pos:end])
        pos = end
    return int(fields[1]), int(fields[2]), data[pos + 1:]


def gfx_text(path):
    """Lines of text drawn with the kernel's font on a 320 x 200 screen
    (QEMU may dump it doubled to 640 x 400) or on a VBE screen such as
    640 x 480 (2.2-vbe-wm), read at its own size. A cell is read only when its
    spacing column and bottom row are all one colour (the background); its
    other pixels are ink where they differ from that colour."""
    import mkfont
    font = {tuple(rows): chr(c) for c, rows in mkfont.read().items() if c != 0x20}
    w, h, rgb = read_ppm(path)
    if w * 200 == h * 320:              # mode 13h, maybe doubled
        sw, sh = 320, 200
    else:                               # 2.2-vbe-wm: a VBE mode, read as is
        sw, sh = w, h
    sx, sy = w // sw, h // sh
    px = [[rgb[((y * sy) * w + x * sx) * 3:((y * sy) * w + x * sx) * 3 + 3]
           for x in range(sw)] for y in range(sh)]
    lines = []
    for oy in range(8):
        for ox in range(6):
            for top in range(oy, sh - 7, 8):
                text = ''
                for left in range(ox, sw - 5, 6):
                    bg = px[top + 7][left + 5]
                    ch = ' '
                    if all(px[top + 7][left + i] == bg for i in range(6)) and \
                            all(px[top + r][left + 5] == bg for r in range(7)):
                        rows = tuple(sum((px[top + r][left + c] != bg) << (4 - c) for c in range(5))
                                     for r in range(7))
                        ch = font.get(rows, ' ')
                    text += ch
                for word in text.split('  '):   # runs of text, two spaces apart
                    word = word.strip()
                    if len(word) >= 2 and word not in lines:
                        lines.append(word)
    five = list(lines)
    for word in prop_text(rgb, w, h, sw, sh):   # 5 x 7 text can half-match a face
        if not any(word in line for line in five) and word not in lines:
            lines.append(word)
    return lines


def prop_text(rgb, w, h, sw, sh):
    """Runs of text drawn in the proportional faces (2.2-propfont,
    tools/fontp*.txt) on a solid background. A glyph is read where its
    columns match exactly, the column after it and the one before the run
    are all background, and so are its clear pixels; a gap one space wide
    (plus its spacing column) is a space, a wider gap ends the run. Needs
    numpy; without it nothing is read."""
    try:
        import numpy as np
    except ImportError:
        return []
    import mkfont
    img = np.frombuffer(rgb, np.uint8)[:w * h * 3].reshape(h, w, 3)[::h // sh, ::w // sw].astype(np.uint32)
    ids = (img[..., 0] << 16) | (img[..., 1] << 8) | img[..., 2]
    words = []
    for _, name, height in mkfont.FACES:
        glyphs = mkfont.read_p(name, height)
        space = len(glyphs[0x20][0])
        first = {}
        for code, rows in glyphs.items():
            if code == 0x20:
                continue
            cols = tuple(sum((rows[r][c] == '#') << r for r in range(height)) for c in range(len(rows[0])))
            first.setdefault(cols[0], []).append((cols, chr(code)))
        for v in first.values():
            v.sort(key=lambda g: -len(g[0]))
        starts = np.array(sorted(first), dtype=np.uint32)
        for colour in np.unique(ids):
            ink = (ids != colour).astype(np.uint32)
            codes = np.zeros((sh - height + 1, sw), np.uint32)
            for r in range(height):
                codes |= ink[r:r + sh - height + 1] << r
            cand = np.argwhere(np.isin(codes[:, 1:], starts) & (codes[:, :-1] == 0))
            done = set()
            for y, x in cand:
                x += 1
                if (y, x) in done:
                    continue
                row = codes[y]
                text, pos = '', x
                while pos < sw:
                    for cols, ch in first.get(int(row[pos]), ()):
                        end = pos + len(cols)
                        if end < sw and row[end] == 0 and tuple(int(v) for v in row[pos:end]) == cols:
                            break
                    else:
                        break
                    done.add((y, pos))
                    text += ch
                    pos = end + 1
                    gap = 0
                    while pos + gap < sw and row[pos + gap] == 0:
                        gap += 1
                    if gap == 0:
                        continue
                    if gap != space + 1:
                        break
                    text += ' '
                    pos += gap
                text = text.strip()
                if len(text) >= 2 and text not in words:
                    words.append(text)
    return words


def gop_text(path):
    """Lines of the 80 x 25 text screen as the GOP console (OS2-HW H.2,
    kernel/drivers/gopcon.asm) draws it: 8 x 16 cells from the top-left
    corner, zoomed by the largest whole number that fits, the 5 x 7 glyph
    at (1, 1) with every row doubled."""
    import mkfont
    font = {tuple(rows): chr(c) for c, rows in mkfont.read().items() if c != 0x20}
    w, h, rgb = read_ppm(path)
    if w < 640 or h < 400:
        return []
    z = min(w // 640, h // 400)

    def px(x, y):
        o = (y * w + x) * 3
        return rgb[o:o + 3]
    lines = []
    for row in range(25):
        text = ''
        for col in range(80):
            x0, y0 = col * 8 * z, row * 16 * z
            bg = px(x0, y0)
            rows = tuple(sum((px(x0 + (1 + c) * z, y0 + (1 + 2 * r) * z) != bg) << (4 - c) for c in range(5))
                         for r in range(7))
            text += font.get(rows, ' ')
        lines.append(text.rstrip())
    return lines


def main():
    args = sys.argv[1:]
    drives = []
    if args[:1] == ['--disk']:
        drives = ['-drive', f'format=raw,file={args[1]},index=1,media=disk']
        args = args[2:]
    if args[:1] == ['--target']:        # installer I.1: the disk to install to
        drives += ['-drive', f'format=raw,file={args[1]},index=2,media=disk']
        args = args[2:]
    if args[:1] == ['--nic']:           # 1.9.4: an NE2000 on QEMU's user network
        drives += ['-netdev', 'user,id=n0',
                   '-device', 'ne2k_isa,netdev=n0,iobase=0x300,irq=9']
        args = args[1:]
    boot = []
    if args[:1] == ['--floppy']:            # boot IMAGE as a floppy (0.9.3)
        boot = ['-boot', 'a']
        args = args[1:]
    cdrom = args[:1] == ['--cdrom']         # boot IMAGE as a CD (I.6)
    if cdrom:
        boot = ['-boot', 'd']
        args = args[1:]
    image, keys = args[0], args[1:]
    extra = os.environ.get('QEMU_EXTRA', '').split()   # e.g. "-cpu 486,-pse"
    tmp = tempfile.mkdtemp()
    path = os.path.join(tmp, 'mon')
    dump = (Path(tmp) / 'vga.bin').as_posix()
    gfx = []                            # text read from graphics mode
    matched_text = {}                   # text observed before the final screen read
    command = [os.environ.get('QEMU_BIN', 'qemu-system-i386'), '-display', 'none',
                             '-drive', (f'format=raw,file={image},index=2,media=cdrom' if cdrom
                                        else f'format=raw,file={image},if=floppy' if boot
                                        else f'format=raw,file={image},index=0,media=disk'),
                             *boot, *drives, *extra]
    qemu = sock = listener = None
    try:
        if os.name == 'nt':
            # Bind before launching QEMU so another process cannot claim the port.
            listener = socket.socket()
            listener.bind(('127.0.0.1', 0))
            listener.listen(1)
            listener.settimeout(5)
            port = listener.getsockname()[1]
            qemu = subprocess.Popen([*command, '-monitor', f'tcp:127.0.0.1:{port}'])
            sock, _ = listener.accept()
            listener.close()
            listener = None
        else:
            qemu = subprocess.Popen([*command, '-monitor', f'unix:{path},server,nowait'])
            for _ in range(50):
                if os.path.exists(path):
                    break
                time.sleep(0.1)
            sock = socket.socket(socket.AF_UNIX)
            sock.connect(path)
        # LM stay (qemu-system-x86_64 + os-lm64.img) pays for every timer IRQ
        # through a 64→32 thunk; under a busy host the guest falls behind the
        # wall-clock pauses that i386 CI already tolerates. 2s pauses burned
        # short guest waits (mousetest) and still flaked; 1.25s + retries.
        lm64 = 'x86_64' in os.environ.get('QEMU_BIN', '')
        time.sleep(2.0 if lm64 else 1.5)
        pause_s = 1.25 if lm64 else 1.0
        text_addr = os.environ.get('QEMU_TEXT', '0xb8000')
        for chunk in keys:
            if chunk == '<pause>':      # let the guest run (see docstring)
                time.sleep(pause_s)
                continue
            # Poll VGA text until a needle appears (long self-tests under LM stay).
            if chunk.startswith('<wait-text:') and chunk.endswith('>'):
                body = chunk[len('<wait-text:'):-1]
                # Optional timeout: <wait-text:needle:45>
                if ':' in body and body.rsplit(':', 1)[-1].isdigit():
                    needle, secs_s = body.rsplit(':', 1)
                    timeout_s = float(secs_s)
                else:
                    needle, timeout_s = body, (45.0 if lm64 else 20.0)
                wait_dump = (Path(tmp) / 'wait.bin').as_posix()
                deadline = time.monotonic() + timeout_s
                while time.monotonic() < deadline:
                    if qemu.poll() is not None:
                        sys.exit(f'QEMU exited while waiting for {needle!r} ({qemu.returncode})')
                    screen = read_text_screen(sock, wait_dump, text_addr)
                    if needle in screen:
                        matched_text[needle] = None
                        break
                    time.sleep(0.5)
                continue
            if chunk == '<gop>':        # OS2-HW H.2: read the GOP console's pixels
                shot = (Path(tmp) / f'gop{len(gfx)}.ppm').as_posix()
                monitor(sock, f'screendump "{shot}"')
                for _ in range(50):
                    if os.path.exists(shot) and os.path.getsize(shot) > 0:
                        break
                    time.sleep(0.1)
                time.sleep(0.2)
                gfx += ['\x00gop: ' + line for line in gop_text(shot) if line]
                continue
            if chunk == '<gfx>':        # read the text off the graphics screen
                shot = (Path(tmp) / f'gfx{len(gfx)}.ppm').as_posix()
                monitor(sock, f'screendump "{shot}"')
                for _ in range(50):
                    if os.path.exists(shot) and os.path.getsize(shot) > 0:
                        break
                    time.sleep(0.1)
                time.sleep(0.2)
                keep = os.environ.get('QEMU_SHOTS')    # 2.2: keep the dumps
                if keep:
                    shutil.copy(shot, os.path.join(keep, f'shot{len(os.listdir(keep))}.ppm'))
                gfx += gfx_text(shot)
                continue
            # 1.9.10: inject relative mouse motion or a button bitmask
            if chunk.startswith('<mouse-move:') and chunk.endswith('>'):
                dx, dy = chunk[len('<mouse-move:'):-1].split(',')
                monitor(sock, f'mouse_move {int(dx)} {int(dy)}')
                continue
            if chunk.startswith('<mouse-btn:') and chunk.endswith('>'):
                monitor(sock, 'mouse_button ' + chunk[len('<mouse-btn:'):-1])
                continue
            if chunk.startswith('<') and chunk.endswith('>') and len(chunk) > 2:
                monitor(sock, 'sendkey ' + chunk[1:-1])
                continue
            for ch in chunk:
                key = KEYMAP.get(ch, ch)
                if ch.isupper():
                    key = 'shift-' + ch.lower()
                monitor(sock, 'sendkey ' + key)
        time.sleep(0.5)
        # OS2-HW H.2: on a UEFI boot the text screen lives in RAM at GOP_SHADOW
        screen = read_text_screen(sock, dump, text_addr)
        print(screen)
        for needle in matched_text:
            if needle not in screen:
                print(needle)
        for line in gfx:
            print(line[1:] if line.startswith('\x00') else 'gfx: ' + line)
    finally:
        if listener is not None:
            listener.close()
        if sock is not None:
            sock.close()
        if qemu is not None:
            qemu.kill()
            qemu.wait()
        shutil.rmtree(tmp)


if __name__ == '__main__':
    main()
