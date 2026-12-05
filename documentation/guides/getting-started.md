# Guides

## Building and running

Requirements for builds are NASM, Python 3, GCC, and GNU binutils targeting x86-64 ELF.
Use QEMU or another PC emulator to run the images.
The machine needs a Pentium Pro-class CPU (CPUID, FPU, PAE) and at least 4 MB of memory.

The quick way (0.9.3):

```bash
tools/build.sh          # build/os.img, build/floppy.img, build/cd.iso, and build/data.img with the sample programs
tools/run.sh            # QEMU: boot os.img with data.img as the data disk
tools/run.sh --lm64     # QEMU x86-64: boot the everyday long-mode image
tools/run.sh --floppy   # the same, booting from the floppy image
```

`build/data.img` is only made when it is missing, so what you save survives a rebuild;
`tools/build.sh --fresh` starts a new one. In the OS, type `ls`, `run files`, `run edit notes`,
`run draw pic`, `run calc`, or `run hello world` (a program from the data disk).

Other emulators:

- **Bochs:** `tools/bochs_smoke.sh` boots the image in Bochs (with Bochs's own BIOS),
  runs a scripted session through `autoexec.bat`, reboots and checks the files are still there.
  Its `bochsrc` is a working starting point for an interactive Bochs setup.
- **VirtualBox / VMware:** convert the images first, e.g.
  `VBoxManage convertfromraw build/os.img os.vdi` (and `data.img`), and attach them to an IDE
  controller as primary master and primary slave. Untested so far.
- **Real hardware:** untested. `build/floppy.img` written to a floppy, or `build/os.img` written
  to a disk that the BIOS boots as a hard disk, should work on a PC with a legacy BIOS (not UEFI-only).
- **Installing to a computer's own disk:** the installer is being built step by step; see
  `install.md`.

The manual way:

```bash
mkdir -p build
sh tools/build-kernel-c.sh "$PWD/build"
cd kernel
nasm -f bin boot.asm -o boot.bin
nasm -f bin -i ../build/ pm.asm -o pm.bin
cat boot.bin pm.bin > os.img
qemu-system-i386 -drive format=raw,file=os.img
```

To use the data disk (0.2.0+), attach a second image as primary slave:

```bash
dd if=/dev/zero of=data.img bs=1M count=1
qemu-system-i386 -drive format=raw,file=os.img,index=0,media=disk \
                 -drive format=raw,file=data.img,index=1,media=disk
```

A blank disk is formatted at first boot. To put programs on it from the host (0.4.0+), use
`tools/sqfs.py` (see `kernel/loader.md`):

```bash
nasm -f bin -i programs/ programs/hello.asm -o hello
python3 tools/sqfs.py data.img format 1024
python3 tools/sqfs.py data.img put hello      # then in the OS: run hello world
```

## Native sqgui smoke demo

SquirrelSoft owns the optional native `sqguidemo` and its Zig build under
`libs/sqgui/os2/`. It uses the existing i386 ELF32 loader and `int 0x80`
window syscalls. Use a SquirrelSoft checkout with the native demo from issue
[`squirrelsoft#30`](https://github.com/squirelworks/squirrelsoft/issues/30).

```sh
tools/build.sh
(cd ../squirrelsoft && sh libs/sqgui/os2/build.sh)
sh tools/smoke-sqgui-demo.sh ../squirrelsoft/libs/sqgui/build/sqguidemo
```

The smoke script needs Python 3 and QEMU on a host that supports the harness's
Unix monitor socket. It creates a temporary SQFS disk, opens the window, sends
Space and Alt+F4, and requires `sqgui: PASS` on return to text mode. The app
must process a paint event and the Space toggle and successfully submit its
frames for this result.

## Regression run

`tools/regress.sh` builds the image and types scripted commands into headless QEMU,
checking the VGA text screen. Needs Python 3 as well. `tools/qemu_screen.py IMAGE KEYS...`
does a single session and prints the screen, which is handy when adding a check.
On Windows, set `QEMU_BIN` to the path to a native QEMU executable. The
Python screen harness uses a temporary loopback monitor connection there.
Uppercase letters and `+ * % ! ? : _` are sent with Shift. In graphics mode the key
`<gfx>` reads the text drawn with the kernel's font off a screen dump (any pixel
offset, any colours) and prints each run of it as a `gfx: ...` line after the text
screen, so a check can look for words in windows (1.6.0).
`<wait-text:NEEDLE>` also reports text observed during a wait if it has vanished
by the final read. When a retryable check exhausts its attempts, the log shows
the final attempt's captured text and graphics output beneath the failure line.

The hidden shell command `trap` executes `ud2` to show the CPU exception report, and
`overflow` makes the shell run off its own stack to show the stack-overflow report (KB-17).

GitHub Actions runs the same suite on every pull request and every push to main
(`.github/workflows/ci.yml`): a quick `build` job, then `regress`, the whole of
`tools/regress.sh` with OVMF installed. A green `regress` check means every check passed;
the run's summary lists any `FAIL` lines and each shard's log is kept as an artifact.
The checks run in parallel shards (`regress shard N`): each builds the images and runs
some of the check groups, the `if in_group NAME` blocks in `tools/regress.sh`, as in
`REGRESS_GROUPS='progs wps' tools/regress.sh`. A group keeps its disk images and servers
to itself, so a new check goes into the group whose disk it uses. A new group also needs
a place in one shard of the CI matrix; `regress` fails if a group is left out.
Each invocation uses its own directory under `TMPDIR` (default `/tmp`). The
script removes it after a successful run and prints its location after a failure.

## Stress run

`tools/soak.py` keeps one QEMU boot busy for a long time and checks that nothing
leaks or breaks: it runs `run stress` five times (threads filling the process table
under preemption, a message ring, a message flood, preempted FPU work, the whole
4 MB heap, thread churn and three programs exec'd at once; see `programs/stress.asm`),
then the three graphics tests ten times while a background thread keeps printing,
then fills `edit` to its 16 KB limit and saves. At the end only the shell may be
left in `ps`, `mem` must report as much free memory as at the start, and `systest`
must pass. `--rounds N` and `--gfx N` make it longer. It prints `soak: PASS` or
`soak: FAIL`. It is not part of `tools/regress.sh`.

`run stress <part>` runs one part on its own: `threads`, `ring`, `flood`, `fpu`,
`heap`, `churn` or `exec`.

## Adding documentation

- Place design notes in `architecture/`.
- Place implementation records in `kernel/`.
- Place how-to material in `guides/`.
- Record version milestones in `releases/`.

Keep entries dated and tied to actual code changes.
