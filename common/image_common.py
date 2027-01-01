# SPDX-License-Identifier: BSD-2-Clause-Patent
# Copyright (c) 2026, Notime2d8
"""What the image builders of the RG Vita Pro (vita_image.py) and the Indiedroid Nova (nova_image.py) share:
running tools, reading Windows' installation file, the NTFS root folder, copying into images, and the setup files
beside this module (setup/, ssh/, tune/)."""

import errno
import hashlib
import os
from pathlib import Path
import shutil
import struct
import subprocess
import time

SECTOR = 512
MiB = 1024 * 1024
HERE = Path(__file__).resolve().parent


def run(*args, **kwargs):
    return subprocess.run([str(a) for a in args], check=True, **kwargs)


def out(*args, **kwargs):
    return subprocess.check_output([str(a) for a in args], text=True, **kwargs)


def say(text):
    print(f'[{time.strftime("%H:%M:%S")}] {text}', flush=True)


def sha256_file(path):
    with open(path, 'rb') as f:
        return hashlib.file_digest(f, 'sha256').hexdigest()


def size_arg(text):
    units = {'G': 1024**3, 'M': 1024**2}
    if text[-1:].upper() in units:
        return int(float(text[:-1]) * units[text[-1:].upper()])
    return int(text)


# -------------------------------------------------- Windows' installation file --

def find_install_image(iso, work):
    """The ISO's sources/install.wim or .esd, extracted into work/; a .wim or .esd as it is."""
    if iso.suffix.lower() in ('.wim', '.esd'):
        return iso
    listing = out('7z', 'l', '-ba', '-slt', iso)
    names = [l.split('=', 1)[1].strip() for l in listing.splitlines() if l.startswith('Path = ')]
    st = iso.stat()
    source = os.fsencode(iso.resolve()) + f'|{st.st_size}|{st.st_mtime_ns}'.encode()
    note = work / 'install.from'                               # which ISO the file in work/ came from
    for want in ('sources/install.wim', 'sources/install.esd'):
        match = [n for n in names if n.replace('\\', '/').lower() == want]
        if match:
            dest = work / Path(want).name
            if not dest.exists() or not note.exists() or note.read_bytes() != source:
                for old in (note, work / 'install.wim', work / 'install.esd'):
                    old.unlink(missing_ok=True)
                say(f'Extracting {want} from {iso.name}.')
                with open(dest.with_suffix('.part'), 'wb') as f:
                    run('7z', 'e', '-so', iso, match[0], stdout=f, stderr=subprocess.DEVNULL)
                dest.with_suffix('.part').rename(dest)
                note.write_bytes(source)
            return dest
    raise SystemExit(f'{iso}: no sources/install.wim or install.esd (is it a Windows 11 ISO?)')


def wim_images(path):
    """The images of a WIM or ESD: index, name, architecture, build, ..."""
    images, cur = [], {}
    for line in out('wimlib-imagex', 'info', path).splitlines():
        key, _, value = line.partition(':')
        key, value = key.strip(), value.strip()
        if key == 'Index':
            cur = {'index': int(value)}
            images.append(cur)
        elif cur and key in ('Name', 'Architecture', 'Build', 'Service Pack Build', 'Edition ID', 'Installation Type',
                             'Default Language'):
            cur[key.lower().replace(' ', '_')] = value
    return images


def windows_editions(images):
    """Without the setup and Windows PE images of an ESD."""
    return [i for i in images if i.get('installation_type', '').lower() == 'client']


def editions(images):
    """One line per edition name, in the file's order, duplicates counted."""
    seen = {}
    for i in windows_editions(images):
        seen.setdefault(i.get('name', '?'), []).append(i)
    lines = []
    for name, same in seen.items():
        first = same[0]
        build = first.get('build', '?') + ('.' + first['service_pack_build'] if first.get('service_pack_build') else '')
        note = f"{first.get('architecture', '?')}, build {build}"
        if first.get('edition_id'):
            note += f", edition ID {first['edition_id']}"
        if len(same) > 1:
            note += f"; {len(same)} images with this name, the first (index {first['index']}) is used"
        lines.append(f'  "{name}" ({note})')
    return '\n'.join(lines)


def cmd_editions(a):
    a.work.mkdir(parents=True, exist_ok=True)
    print(f'Editions in {a.iso.name} (pick one with --edition "<name>"):')
    print(editions(wim_images(find_install_image(a.iso, a.work))))


def pick_edition(images, name, file):
    """The ARM64 image with this edition name."""
    pick = [i for i in windows_editions(images) if i.get('name', '').lower() == name.lower()]
    if not pick:
        raise SystemExit(f'No edition named "{name}" in {file.name}. It has:\n{editions(images)}')
    if pick[0].get('architecture', '').lower() not in ('arm64', 'aarch64'):
        raise SystemExit(f"{pick[0]['name']} is {pick[0].get('architecture')}, not ARM64: use a Windows 11 ARM64 file.")
    return pick[0]


# ------------------------------------------------------------------ volumes --

def make_ntfs(ntfs, size, label, start):
    """An empty NTFS volume in its own file, for a partition that starts at sector start."""
    ntfs.unlink(missing_ok=True)
    with open(ntfs, 'xb') as f:
        f.truncate(size)
    run('mkntfs', '-F', '-Q', '-L', label, '-s', SECTOR, '-p', start, '-H', 255, '-S', 63, ntfs,
        stdout=subprocess.DEVNULL)


def root_attributes(ntfs):
    """The root folder is hidden and system on an NTFS drive (mkntfs sets that, applying the WIM clears it). Without
    it Windows takes the drive for damaged from the first start: "file attributes flag 0x0 in file 0x5"."""
    with open(ntfs, 'r+b') as f:
        boot = f.read(512)
        sector, per = struct.unpack_from('<HB', boot, 11)
        cluster, size = sector * per, struct.unpack_from('<b', boot, 64)[0]
        size = 1 << -size if size < 0 else size * cluster
        at = struct.unpack_from('<Q', boot, 48)[0] * cluster + 5 * size
        f.seek(at)
        record = f.read(size)
        first = struct.unpack_from('<H', record, 20)[0]
        kind, _, resident = struct.unpack_from('<IIB', record, first)
        if record[:4] != b'FILE' or struct.unpack_from('<I', record, 44)[0] != 5 or kind != 0x10 or resident:
            raise SystemExit(f'{ntfs}: the root folder has no plain file record')
        flags = first + struct.unpack_from('<H', record, first + 20)[0] + 32
        old = struct.unpack_from('<I', record, flags)[0]
        f.seek(at + flags)
        f.write(struct.pack('<I', old | 6))
    say(f'Root folder attributes: {old:#x} -> {old | 6:#x}')


def check_ntfs_file(ntfs, name, sha):
    with subprocess.Popen(['ntfscat', str(ntfs), name], stdout=subprocess.PIPE) as p:
        got = hashlib.file_digest(p.stdout, 'sha256').hexdigest()
    if p.returncode or got != sha:
        raise SystemExit(f'NTFS: {name} reads back differently')


def copy_extents(src, dst, first, length, dst_offset):
    """Copy a range between open files, leaving holes as holes."""
    end = first + length
    offset = first
    while offset < end:
        try:
            data = os.lseek(src, offset, os.SEEK_DATA)
        except OSError as error:
            if error.errno != errno.ENXIO:
                raise
            break
        if data >= end:
            break
        stop = min(os.lseek(src, data, os.SEEK_HOLE), end)
        offset = data
        while offset < stop:
            amount, to = min(32 * MiB, stop - offset), dst_offset + offset - first
            try:
                amount = os.copy_file_range(src, dst, amount, offset, to)
            except OSError as error:                           # not between two disks (--output), nor on every file system
                if error.errno not in (errno.EXDEV, errno.EINVAL, errno.ENOSYS, errno.EOPNOTSUPP):
                    raise
                amount = os.pwrite(dst, os.pread(src, amount, offset), to)
            if not amount:
                raise OSError('short copy')
            offset += amount


def compare(a, a_off, b, b_off, length, what):
    a.seek(a_off)
    b.seek(b_off)
    while length:
        chunk = min(length, 16 * MiB)
        if a.read(chunk) != b.read(chunk):
            raise SystemExit(f'{what}: mismatch near byte {b.tell()}')
        length -= chunk


# -------------------------------------------------------------- setup files --

def copy_tree(src, dst):
    for f in sorted(src.rglob('*')):
        if f.is_file():
            t = dst / f.relative_to(src)
            t.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(f, t)


def put_ssh(dst, board, device, log):
    """ssh/: Enable-<board>Ssh.ps1 and .cmd, key-only SSH for testing. The key's file is <board>_ed25519.pub; log is
    the start of the log files' names. The README beside them is each board's own."""
    dst.mkdir(parents=True, exist_ok=True)
    for f in ('Enable-Ssh.ps1', 'Enable-Ssh.cmd'):
        text = (HERE / 'ssh' / f).read_text(encoding='ascii')
        for old, new in {'@BOARD@': board, '@DEVICE@': device, '@KEY@': f'{board.lower()}_ed25519', '@LOG@': log}.items():
            text = text.replace(old, new)
        (dst / f.replace('Enable-', f'Enable-{board}')).write_bytes(text.replace('\n', '\r\n').encode('ascii'))


def ssh_key(path):
    """The text of an ed25519 public key file."""
    key = path.read_text().strip()
    if not key.startswith('ssh-ed25519 '):
        raise SystemExit(f'{path}: not an ed25519 public key')
    return key + '\n'


def put_wifi_profile(xml, dst):
    """A Wi-Fi network for the first sign-in, with its password in clear."""
    text = xml.read_text(encoding='utf-8-sig')
    if '<WLANProfile' not in text or '<keyMaterial>' not in text:
        raise SystemExit(f'{xml}: not a Wi-Fi profile exported with key=clear')
    dst.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(xml, dst)
    say('Wi-Fi: the image holds the password of this network; keep it to yourself.')
