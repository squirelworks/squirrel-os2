#!/usr/bin/env python3
"""Host-side SQFS tool for Squirrel-OS/2 data disks (original code).

  sqfs.py IMAGE format [SIZE_KB] [--v1]
                                     create/overwrite IMAGE as an empty SQFS disk
                                     (256 entries; --v1: the 64 of version 1)
  sqfs.py IMAGE ls                   list every file and directory, with paths
  sqfs.py IMAGE put HOSTFILE [PATH]  copy a host file in (replaces PATH)
  sqfs.py IMAGE get PATH [HOSTFILE]  copy a file out (stdout without HOSTFILE)
  sqfs.py IMAGE rm PATH              delete a file or an empty directory
  sqfs.py IMAGE mkdir PATH           make a directory

Paths use '/' between directories (0.8.0); they always start at the root.
Names may have up to 63 characters (2.7): a longer one than 15 gets a short
alias ("quarterly-rep~1") in its entry and its whole name in continuation
entries, as kernel/fslfn.asm writes them; either name finds it.
Since 2.7 a disk's table has the size its superblock gives (version 2:
16 sectors, 256 entries); version 1 disks keep 4 sectors, 64 entries.
Directories go only in entries 0..253 (an id is the index + 1, in a byte).
The format matches kernel/fs.asm and documentation/kernel/filesystem.md.
"""
import os
import struct
import sys

SECTOR = 512
MAGIC = 0x53465153
VERSION = 2
DIR_LBA, DIR_SECTS, DIR_SECTS1 = 1, 16, 4   # 2.7: 256 entries; version 1: 64
DIRENT = 32
MAXDIRS = 254                               # directories in entries 0..253
NAMELEN = 16
KIND_FILE, KIND_DIR, KIND_LFN = 0, 1, 2
LNAMEMAX, PART = 63, 23            # 2.7: long names, characters per part


class Entry:
    def __init__(self, raw):
        self.raw = bytes(raw)
        self.name = raw[:NAMELEN].split(b'\0')[0].decode('latin-1')
        self.start, self.size, self.cap = struct.unpack_from('<III', raw, NAMELEN)
        self.parent, self.kind, self.lfn = raw[28], raw[29], raw[30]

    def pack(self):
        if self.kind == KIND_LFN and self.name:
            return self.raw            # a long name's part, as written
        raw = self.name.encode('latin-1').ljust(NAMELEN, b'\0')
        raw += struct.pack('<IIIBBBB', self.start, self.size, self.cap,
                           self.parent, self.kind, self.lfn, 0)
        return raw

    def clear(self):
        self.name, self.start, self.size, self.cap = '', 0, 0, 0
        self.parent = self.kind = self.lfn = 0
        self.raw = bytes(DIRENT)

    def is_part(self):
        return bool(self.name) and self.kind == KIND_LFN and self.parent == 0xFF


def name_sum(name16):
    s = 0
    for c in name16:
        s = ((s >> 1) | ((s & 1) << 7)) + c & 0xFF
    return s


class Disk:
    def __init__(self, path):
        self.path = path
        with open(path, 'rb') as f:
            self.data = bytearray(f.read())
        if len(self.data) < SECTOR:
            sys.exit('sqfs: image too small')
        magic, ver, self.total, dlba, dsects, data = struct.unpack_from('<IIIIII', self.data, 0)
        if magic != MAGIC:
            sys.exit('sqfs: not an SQFS disk (run format first)')
        if ver < 2:
            dsects = DIR_SECTS1
        elif dlba != DIR_LBA or not 0 < dsects <= DIR_SECTS or data != DIR_LBA + dsects:
            sys.exit('sqfs: unknown directory layout')
        self.data_lba = DIR_LBA + dsects
        # SB_TOTAL excludes the reserved last sector. A v2 table can be
        # smaller than v1's, so check capacity after resolving the geometry.
        if self.total <= self.data_lba or (self.total + 1) * SECTOR > len(self.data):
            sys.exit('sqfs: image size does not match its superblock')
        self.maxfiles = dsects * SECTOR // DIRENT
        base = DIR_LBA * SECTOR
        self.entries = [Entry(self.data[base + i * DIRENT:base + (i + 1) * DIRENT])
                        for i in range(self.maxfiles)]

    def save(self):
        base = DIR_LBA * SECTOR
        for i, e in enumerate(self.entries):
            self.data[base + i * DIRENT:base + (i + 1) * DIRENT] = e.pack()
        with open(self.path, 'r+b') as f:
            f.write(self.data)

    def find_in(self, name, parent):
        for e in self.entries:
            if (e.name and not e.is_part() and e.parent == parent
                    and name in (e.name, self.long_name(e))):
                return e
        return None

    def parts_of(self, e):
        i = self.entries.index(e)
        return [x for x in self.entries if x.is_part() and x.raw[30] == i]

    def long_name(self, e):
        """The whole name: the alias's parts put together (2.7)."""
        if not e.lfn:
            return e.name
        i, s = self.entries.index(e), name_sum(e.pack()[:NAMELEN])
        parts = {x.raw[31]: x for x in self.entries
                 if x.is_part() and x.raw[30] == i and x.raw[23] == s}
        if sorted(parts) != list(range(1, e.lfn + 1)):
            return e.name
        return ''.join(parts[k].raw[:PART].split(b'\0')[0].decode('latin-1')
                       for k in sorted(parts))

    def set_name(self, e, name, parent):
        for x in self.parts_of(e):
            x.clear()
        e.lfn = 0
        if len(name) <= NAMELEN - 1:
            e.name = name
            return
        need = (len(name) + PART - 1) // PART
        free = [x for x in self.entries if not x.name and x is not e]
        if len(free) < need:
            sys.exit('sqfs: directory full')
        taken = set()
        for x in self.entries:
            if x.name and not x.is_part() and x.parent == parent and x is not e:
                taken |= {x.name, self.long_name(x)}
        for k in range(1, 100):
            alias = name[:NAMELEN - 2 - len(str(k))] + '~' + str(k)
            if alias not in taken:
                break
        else:
            sys.exit('sqfs: no free short alias for %r' % name)
        e.name, e.lfn = alias, need
        s = name_sum(e.pack()[:NAMELEN])
        i = self.entries.index(e)
        for k in range(need):
            x = free[k]
            raw = name[k * PART:(k + 1) * PART].encode('latin-1').ljust(PART, b'\0')
            raw += bytes([s]) + bytes(4) + bytes([0xFF, KIND_LFN, i, k + 1])
            x.__init__(raw)

    def dir_id(self, e):
        return self.entries.index(e) + 1

    def split(self, path):
        """path -> (directory id, last name); exits if a directory is missing."""
        parts = [p for p in path.split('/') if p and p != '.']
        if not parts:
            sys.exit('sqfs: bad path %r' % path)
        parent = 0
        for p in parts[:-1]:
            e = self.find_in(p, parent)
            if e is None or e.kind != KIND_DIR:
                sys.exit('sqfs: no directory %r in %r' % (p, path))
            parent = self.dir_id(e)
        return parent, parts[-1]

    def lookup(self, path):
        parent, name = self.split(path)
        return self.find_in(name, parent)

    def path_of(self, e):
        names = [self.long_name(e)]
        seen = 0
        while e.parent and seen < self.maxfiles:
            e = self.entries[e.parent - 1]
            names.append(self.long_name(e))
            seen += 1
        return '/'.join(reversed(names))

    def new_entry(self, path, kind):
        parent, name = self.split(path)
        check_name(name)
        room = self.entries[:MAXDIRS] if kind == KIND_DIR else self.entries
        free = [x for x in room if not x.name]
        if not free:
            sys.exit('sqfs: directory full')
        e = free[0]
        e.clear()
        e.name, e.parent, e.kind = '?', parent, kind
        self.set_name(e, name, parent)
        return e

    def alloc(self, sectors):
        lba = self.data_lba
        while lba + sectors <= self.total:
            clash = [e for e in self.entries if e.name and e.cap
                     and e.start < lba + sectors and lba < e.start + e.cap]
            if not clash:
                return lba
            lba = max(e.start + e.cap for e in clash)
        sys.exit('sqfs: disk full')


def check_name(name):
    if (not name or len(name) > LNAMEMAX or name in ('.', '..')
            or any(c < ' ' or c > '~' or c == '/' for c in name)):
        sys.exit('sqfs: bad name %r' % name)


def main(argv):
    if len(argv) < 3:
        sys.exit(__doc__)
    path, cmd, args = argv[1], argv[2], argv[3:]
    if cmd == 'format':
        v1 = '--v1' in args
        args = [a for a in args if a != '--v1']
        size = int(args[0]) * 1024 if args else 1024 * 1024
        sects = DIR_SECTS1 if v1 else DIR_SECTS
        if size // SECTOR < DIR_LBA + sects + 2:
            sys.exit('sqfs: image too small')
        with open(path, 'wb') as f:
            f.truncate(size)
            sb = struct.pack('<IIIIII', MAGIC, 1 if v1 else VERSION, size // SECTOR - 1,
                             DIR_LBA, sects, DIR_LBA + sects)
            f.write(sb)
        return
    d = Disk(path)
    if cmd == 'ls':
        for e in d.entries:
            if e.name and not e.is_part():
                if e.kind == KIND_DIR:
                    print('%-24s  <dir>' % (d.path_of(e) + '/'))
                else:
                    print('%-24s %6d' % (d.path_of(e), e.size))
    elif cmd == 'put':
        src = args[0]
        dest = args[1] if len(args) > 1 else os.path.basename(src)
        with open(src, 'rb') as f:
            body = f.read()
        e = d.lookup(dest)
        if e is not None and e.kind == KIND_DIR:
            sys.exit('sqfs: %r is a directory' % dest)
        if e is not None:
            e.cap = 0          # free the old extent before allocating
        else:
            e = d.new_entry(dest, KIND_FILE)
        sectors = max(1, (len(body) + SECTOR - 1) // SECTOR)
        e.start, e.size, e.cap = d.alloc(sectors), len(body), sectors
        d.data[e.start * SECTOR:e.start * SECTOR + len(body)] = body
        d.save()
    elif cmd == 'get':
        e = d.lookup(args[0])
        if e is None or e.kind == KIND_DIR:
            sys.exit('sqfs: not found')
        body = bytes(d.data[e.start * SECTOR:e.start * SECTOR + e.size])
        if len(args) > 1:
            with open(args[1], 'wb') as f:
                f.write(body)
        else:
            sys.stdout.buffer.write(body)
    elif cmd == 'rm':
        e = d.lookup(args[0]) or sys.exit('sqfs: not found')
        if e.kind == KIND_DIR and any(x.name and x.parent == d.dir_id(e)
                                      for x in d.entries):
            sys.exit('sqfs: directory not empty')
        for x in d.parts_of(e):
            x.clear()
        e.clear()
        d.save()
    elif cmd == 'mkdir':
        if d.lookup(args[0]) is not None:
            sys.exit('sqfs: %r exists' % args[0])
        d.new_entry(args[0], KIND_DIR)
        d.save()
    else:
        sys.exit(__doc__)


if __name__ == '__main__':
    main(sys.argv)
