#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-2-Clause-Patent
# Copyright (c) 2026, Notime2d8
"""Small in-place edit of an offline registry hive: change the last letter of
a key's name. Enough to take one hardware ID out of WinPE's driver index
without Windows or hivex. The hive must be clean (both sequence numbers equal),
so no transaction log is replayed over the edit."""

import struct

BASE = 4096
NONE = 0xFFFFFFFF


class Hive:
    def __init__(self, data):
        self.d = bytearray(data)
        if self.d[:4] != b'regf':
            raise ValueError('not a registry hive')
        one, two = struct.unpack_from('<II', self.d, 4)
        if one != two:
            raise ValueError('the hive has a pending transaction log')
        self.root = struct.unpack_from('<I', self.d, 36)[0]

    def _cell(self, off):
        return BASE + off + 4

    def name(self, off):
        p = self._cell(off)
        if self.d[p:p + 2] != b'nk':
            raise ValueError('bad key cell')
        flags = struct.unpack_from('<H', self.d, p + 2)[0]
        n = struct.unpack_from('<H', self.d, p + 72)[0]
        raw = bytes(self.d[p + 76:p + 76 + n])
        return raw.decode('latin-1' if flags & 0x20 else 'utf-16-le')

    def children(self, off):
        """[(key offset, position of its hash in the list or None)]"""
        p = self._cell(off)
        lst = struct.unpack_from('<I', self.d, p + 28)[0]
        return [] if lst == NONE else self._list(lst)

    def _list(self, off):
        p = self._cell(off)
        kind, count = bytes(self.d[p:p + 2]), struct.unpack_from('<H', self.d, p + 2)[0]
        res = []
        if kind in (b'lh', b'lf'):
            for i in range(count):
                e = p + 4 + 8 * i
                res.append((struct.unpack_from('<I', self.d, e)[0], (kind, e + 4)))
        elif kind == b'li':
            for i in range(count):
                res.append((struct.unpack_from('<I', self.d, p + 4 + 4 * i)[0], None))
        elif kind == b'ri':
            for i in range(count):
                res += self._list(struct.unpack_from('<I', self.d, p + 4 + 4 * i)[0])
        else:
            raise ValueError(f'unknown subkey list {kind}')
        return res

    def find(self, path):
        """(siblings, index) of the key at path."""
        off, sib, idx = self.root, None, None
        for part in path.split('\\'):
            sib = self.children(off)
            hit = [i for i, (o, _) in enumerate(sib) if self.name(o).lower() == part.lower()]
            if not hit:
                raise KeyError(path)
            idx = hit[0]
            off = sib[idx][0]
        return sib, idx

    def has(self, path):
        try:
            self.find(path)
            return True
        except KeyError:
            return False

    def rename_last_letter(self, path, letter):
        sib, i = self.find(path)
        off, hashpos = sib[i]
        old = self.name(off)
        new = old[:-1] + letter
        # The list is sorted by upper-case name: the new name must keep its place.
        if i and not self.name(sib[i - 1][0]).upper() < new.upper():
            raise ValueError('new name breaks the sort order')
        if i + 1 < len(sib) and not new.upper() < self.name(sib[i + 1][0]).upper():
            raise ValueError('new name breaks the sort order')
        p = self._cell(off)
        if not struct.unpack_from('<H', self.d, p + 2)[0] & 0x20:
            raise ValueError('not a plain ASCII key name')
        n = struct.unpack_from('<H', self.d, p + 72)[0]
        self.d[p + 76 + n - 1] = ord(letter)
        if hashpos:
            kind, at = hashpos
            if kind == b'lh':
                h = 0
                for c in new.upper():
                    h = (h * 37 + ord(c)) & 0xFFFFFFFF
                struct.pack_into('<I', self.d, at, h)
            else:
                self.d[at:at + 4] = new[:4].encode('latin-1').ljust(4, b'\0')
        return new
