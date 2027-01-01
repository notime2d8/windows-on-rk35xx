#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-2-Clause-Patent
# Copyright (c) 2026, Notime2d8
"""Build an Indiedroid Nova (RK3588S) Windows 11 test image on Linux, for a
microSD card or an eMMC module (the same file). Based on the RG Vita Pro's
vita_image.py.

The disk holds, from the start:

  0 - 16 MiB  the firmware: idblock at sector 64, partition "uboot" at
              2048-18431 with the FIT and the UEFI variables
  NOVA        FAT32: the deployment scripts and the logs
  Nova EFI    FAT32, the EFI system partition: WinPE until the deployment
              writes Windows' boot files there; WinPE stays as the rescue entry
  MSR         Microsoft reserved
  Windows     NTFS: Windows applied from the ISO or ESD, and NovaPayload.wim
              (drivers and tools for C:\\NovaTools). With --compact Windows is
              in install.wim, which the deployment unpacks compressed: only
              Windows' own tools can write such files

Why WinPE is on the EFI partition: the firmware lists a Windows for every EFI
partition with \\EFI\\Microsoft\\Boot\\bootmgfw.efi and hides its system picker
while any FAT volume has \\sources\\boot.wim. So the WIM is in \\nova-pe, and the
same partition turns from "starts WinPE" into "Windows" when it is deployed.

Steps (build.sh runs them in this order):
  windows  ISO/ESD -> windows.ntfs
  stage    packages + image/ -> stage/nova, stage/winpe, NovaPayload.wim
  card     firmware + WinPE + stage + windows.ntfs -> the image
  verify   reads a finished image back and checks it

Needs: wimlib-imagex (with NTFS-3G), 7z, mtools, sfdisk, sgdisk, mkntfs,
ntfscp, ntfscat, ntfsls, fsck.fat.
"""

import argparse
import hashlib
import json
from pathlib import Path
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import time
import uuid

import regf

REPO = Path(__file__).resolve().parents[1]
COMMON = REPO.parent / 'common'                                # what both boards' builders share
sys.path.insert(0, str(COMMON))
from image_common import (  # noqa: E402
    MiB, SECTOR, check_ntfs_file, cmd_editions, compare, copy_extents, find_install_image, make_ntfs, out, pick_edition,
    put_ssh, put_wifi_profile, root_attributes, run, say, sha256_file, size_arg, ssh_key, wim_images)

FIRMWARE_SECTORS = 32768                   # 16 MiB reserved
UBOOT = (2048, 16384)
NOVA = (32768, 256 * 2048)                 # 256 MiB
ESP = (NOVA[0] + NOVA[1], 640 * 2048)      # 640 MiB: boot.wim is 340
MSR = (ESP[0] + ESP[1], 16 * 2048)
WINDOWS_START = MSR[0] + MSR[1]
TYPE_DATA = 'EBD0A0A2-B9E5-4433-87C0-68B6B72699C7'
TYPE_ESP = 'C12A7328-F81F-11D2-BA4B-00A0C93EC93B'
TYPE_MSR = 'E3C9E316-0B5C-4DB8-817D-F92DF00215AE'
PE_WIM = 'nova-pe/boot.wim'                # same length as sources/boot.wim (BCD edit)
STORE = '/Windows/System32/DriverStore/FileRepository'
TEXT = ('.cmd', '.ps1', '.reg', '.xml', '.txt')
# What a boot from either disk needs: the microSD slot's controller, the GPIO
# controller its card-detect line hangs on, and the eMMC's controller.
RUNTIMES = ('vc_redist.arm64.exe', 'vc_redist.x64.exe')
BOOT_DRIVERS = {'rk3xgpio': 'RKCP3002', 'dwcmshc': 'RKCPFE2C', 'dwcsdhc': 'RKCP0D40'}
STAGE_FOLDER = {'offline': 'Drivers/Offline', 'desktop': 'Drivers/Desktop', 'optional': 'Optional'}


# ---------------------------------------------------------------- windows --

def cmd_windows(a):
    work = a.work
    work.mkdir(parents=True, exist_ok=True)
    wim = find_install_image(a.iso, work)
    image = pick_edition(wim_images(wim), a.edition, a.iso)
    build = image.get('build', '')
    if build != '26300':
        print(f'Warning: build {build}. This image is made for and tested with Windows 11 26H2 (26300); some of its '
              'drivers (USB 2.0) do not load before 24H2 (26100).', file=sys.stderr)
        if not a.any_build:
            raise SystemExit('Stopping. Use a 26H2 file, or pass --any-build to try anyway.')
    size = a.size_bytes - WINDOWS_START * SECTOR - MiB
    size -= size % MiB
    if size < 20 * 1024 * MiB:
        raise SystemExit('--size is too small: Windows needs a partition of at least 20 GiB.')
    ntfs = work / 'windows.ntfs'
    say(f"{'Packing' if a.compact else 'Applying'} {image['name']} ({build}) to the Windows partition ({size // MiB} MiB); 2 to 8 minutes.")
    make_ntfs(ntfs, size, 'Windows', WINDOWS_START)
    if a.compact:
        one = work / 'compact.wim'
        one.unlink(missing_ok=True)
        run('wimlib-imagex', 'export', wim, image['index'], one, '--compress=LZX', stdout=subprocess.DEVNULL)
        run('ntfscp', ntfs, one, '/install.wim')
        check_ntfs_file(ntfs, '/install.wim', sha256_file(one))
        say(f'install.wim: {one.stat().st_size // MiB} MiB')
        one.unlink()
    else:
        run('wimlib-imagex', 'apply', wim, image['index'], ntfs, stdout=subprocess.DEVNULL)
        root_attributes(ntfs)
    (work / 'windows.json').write_text(json.dumps({
        'name': image['name'], 'build': build, 'revision': image.get('service_pack_build', ''), 'bytes': size,
        'language': image.get('default_language') or 'en-US'}) + '\n')
    say(f'Windows partition ready: {ntfs}')


# ------------------------------------------------------------------ stage --

BOARD = None          # another board's board.json (--board); None: the Indiedroid Nova


def board_text(text):
    """The Nova's name in what people read, as another board's. File, folder, volume and task names stay."""
    if not BOARD:
        return text
    name, account = BOARD['name'], BOARD['account']
    if name[0] in 'AEIO':
        text = re.sub(r'\ba (?=Nova [a-z])', 'an ', text)
    text = text.replace('INDIEDROID-NOVA', BOARD['computer']).replace('Indiedroid Nova', name)
    text = text.replace('Nova-Windows*.img', BOARD['image'] + '-Windows*.img')
    text = re.sub(r'(<(?:Name|DisplayName|Username)>|\b[Aa]ccount )Nova\b', lambda m: m[1] + account, text)
    return re.sub(r'(?<![\w\\.\'-])(?<!Namespace )Nova(?= [A-Za-z])(?! -)', name, text)


def put(src, dst, replace=None):
    """Copy a file; our text files become CRLF, which cmd and Windows setup want."""
    dst.parent.mkdir(parents=True, exist_ok=True)
    if src.suffix.lower() in TEXT:
        text = src.read_text(encoding='ascii')
        for old, new in (replace or {}).items():
            if old not in text:
                raise SystemExit(f'{src}: {old} not found')
            text = text.replace(old, new)
        text = board_text(text)
        dst.write_bytes(text.replace('\n', '\r\n').encode('ascii'))
    else:
        shutil.copyfile(src, dst)


def put_tree(src, dst):
    for f in sorted(src.rglob('*')):
        if f.is_file():
            put(f, dst / f.relative_to(src))


def put_tune(dst):
    """The shared VitaTune.ps1 (ads, suggestions, Copilot, telemetry, background tasks). Windows Defender is not touched here: its scheduled scans and cloud checks stay on."""
    src = COMMON / 'tune/VitaTune.ps1'
    drop = [l + '\n' for l in src.read_text(encoding='ascii').splitlines()
            if '\\Windows Defender\\' in l]
    if len(drop) != 8:
        raise SystemExit(f'{src}: {len(drop)} Windows Defender lines, expected 8; look at put_tune')
    put(src, dst / src.name, {
        **{l: '' for l in drop},
        "$Agent = 'C:\\VitaTools\\Tune'": "$Agent = 'C:\\NovaTools\\Tune'",
        "# Firewall, Defender's engine (only its scheduled scans and cloud reporting are turned off), SSH,":
        '# Firewall, Defender (the Nova image leaves out the lines about it), SSH,'})
    put(COMMON / 'tune/LICENSE-GPL-2.0.txt', dst / 'LICENSE-GPL-2.0.txt')


def load_packages(pk):
    """packages.json, every file checked against its hash."""
    data = json.loads((pk / 'packages.json').read_text())
    for p in data['packages']:
        if p['stage'] not in STAGE_FOLDER:
            raise SystemExit(f"{p['name']}: unknown stage {p['stage']}")
        folder = pk / p['path']
        have = {f.relative_to(folder).as_posix() for f in folder.rglob('*') if f.is_file()}
        if have != set(p['files']):
            raise SystemExit(f"{folder}: files differ from packages.json: {sorted(have ^ set(p['files']))}")
        for name, sha in p['files'].items():
            if sha256_file(folder / name) != sha:
                raise SystemExit(f'{folder / name}: hash differs from packages.json')
    for name, sha in data['certificates'].items():
        if sha256_file(pk / 'Certs' / name) != sha:
            raise SystemExit(f'{name}: hash differs from packages.json')
    offline = {p['name'] for p in data['packages'] if p['stage'] == 'offline'}
    if not offline >= set(BOOT_DRIVERS):
        raise SystemExit(f'offline packages missing: {sorted(set(BOOT_DRIVERS) - offline)}; Windows could not start')
    if any(n.startswith('mali') for n in offline):
        raise SystemExit('the GPU driver must not be an offline package')
    return data


def board_packages(data, packages):
    """The Nova's packages without what the board lacks, plus the board's own."""
    names = {p['name'] for p in data['packages']}
    if not set(BOARD['leave_out']) <= names:
        raise SystemExit(f"board.json leaves out unknown packages: {sorted(set(BOARD['leave_out']) - names)}")
    own = {p['name'] for p in BOARD['packages']}
    data['packages'] = [p for p in data['packages'] if p['name'] not in own.union(BOARD['leave_out'])]
    for p in BOARD['packages']:
        src = packages / p['name']
        files = {f.name: sha256_file(f) for f in sorted(src.iterdir())} if src.is_dir() else {}
        if not {p['inf'], p['name'] + '.sys', p['name'] + '.cat'} <= set(files):
            raise SystemExit(f"{src}: not a driver package; build it with woa-rockchip's tools/driver-build/build.py")
        data['packages'].append({**p, 'path': f"{'Offline' if p['stage'] == 'offline' else 'Desktop'}/{p['name']}", 'files': files})
    data['packages'].sort(key=lambda p: p['order'])
    data['board'] = BOARD['name']
    return {p['name']: packages / p['name'] for p in BOARD['packages']}


def certs_reg(certs):
    """A .reg file that puts the certificates into the offline SOFTWARE hive's
    machine stores Root and TrustedPublisher, as certutil would online.
    Blob: property records (id, 1, length, data): 3 = SHA-1, 32 = the certificate."""
    lines = ['Windows Registry Editor Version 5.00', '']
    for cer in certs:
        der = cer.read_bytes()
        if der[:1] != b'\x30':
            raise SystemExit(f'{cer}: not a DER certificate')
        sha1 = hashlib.sha1(der).digest()
        blob = b''.join(struct.pack('<III', prop, 1, len(d)) + d for prop, d in ((3, sha1), (32, der)))
        for store in ('ROOT', 'TrustedPublisher'):
            lines += [f'[HKEY_LOCAL_MACHINE\\NOVASOFT\\Microsoft\\SystemCertificates\\{store}\\Certificates\\{sha1.hex().upper()}]',
                      '"Blob"=hex:' + ','.join(f'{b:02x}' for b in blob), '']
    return '\r\n'.join(lines).encode('ascii')


def cmd_stage(a):
    global BOARD
    pk, stage, work = a.packages, a.stage, a.work
    if stage.exists():
        shutil.rmtree(stage)
    data = load_packages(pk)
    own = {}
    if a.board:
        BOARD = json.loads((a.board / 'board.json').read_text())
        own = board_packages(data, a.board_packages)
    built = time.gmtime()
    info = json.loads((work / 'windows.json').read_text())
    note = (f"{data['board'].split(' (')[0]} Windows TEST image\r\nWindows: {info['name']} {info['build']}.{info['revision']}\r\n"
            f"Firmware: {a.firmware.name}, sha256 {sha256_file(a.firmware)}\r\n"
            f"Built: {time.strftime('%Y-%m-%d %H:%M:%S', built)} UTC\r\n"
            f"Kernel debugger: {'on' if a.kd else 'off'}\r\nDriver packages: "
            + ', '.join(f"{p['name']} {p['version']}" for p in data['packages']) + '\r\n').encode('ascii', 'replace')

    # The NOVA volume (FAT32).
    nova = stage / 'nova'
    put_tree(REPO / 'image/card', nova)
    (nova / 'Nova-Build.txt').write_bytes(note)
    (nova / 'NovaLogs').mkdir()
    (nova / 'NovaLogs/README.txt').write_bytes(
        b'deploy.log: Windows PE. windows\\: copies made in Windows. rescue\\: copies made by the rescue menu.\r\n')
    if a.kd:
        (nova / 'NovaKd.tag').write_bytes(b'deploy-nova.cmd turns the kernel debugger on\r\n')

    # X:\Nova in WinPE.
    pe = stage / 'winpe'
    put_tree(REPO / 'image/winpe', pe)
    (pe / 'startnet.cmd').rename(stage / 'startnet.cmd')
    gpt = REPO / 'tools/novagpt/novagpt.exe'          # built here, else the one that came with the packages
    shutil.copyfile(gpt if gpt.is_file() else pk / 'novagpt.exe', pe / 'novagpt.exe')
    for name in (*BOOT_DRIVERS, 'rkohci'):
        if (pk / 'Offline' / name).is_dir():
            shutil.copytree(pk / 'Offline' / name, pe / name)

    # C:\NovaTools, as NovaPayload.wim on the Windows partition.
    pay = stage / 'payload'
    put_tree(REPO / 'image/NovaTools', pay)
    put_ssh(pay / 'RemoteAccess', 'Nova', BOARD['name'] if BOARD else 'Indiedroid Nova', 'C:\\NovaTools\\Logs\\NovaSsh')
    put_tree(COMMON / 'setup', pay / 'Setup')
    lang = info.get('language', 'en-US')
    answers = {'@TIMEZONE@': a.timezone, '0409:00000409': '0409:00000409' if lang == 'en-US' else lang, '>en-US<': f'>{lang}<'}
    for f in sorted((REPO / 'image/setup').iterdir()):
        put(f, pay / 'Setup' / f.name, answers if f.name == 'unattend.xml' else None)
    put_tune(pay / 'Tune')
    (pay / 'Setup/BuildTime.txt').write_bytes(time.strftime('%Y-%m-%dT%H:%M:%SZ\r\n', built).encode())
    (pay / 'Nova-Build.txt').write_bytes(note)
    (pay / 'packages.json').write_text(json.dumps(data, indent=2) + '\n')
    optional = []
    for p in data['packages']:
        shutil.copytree(own.get(p['name'], pk / p['path']), pay / STAGE_FOLDER[p['stage']] / p['name'])
        if p['stage'] == 'optional':
            optional.append(f"{p['name']}: {p['why']}\r\n  pnputil /add-driver C:\\NovaTools\\Optional\\{p['name']}\\{p['inf']} /install\r\n")
    if optional:
        (pay / 'Optional/README.txt').write_bytes(
            ('Not installed. Turn the option on in the firmware setup first, then from an administrator prompt:\r\n\r\n'
             + '\r\n'.join(optional)).encode('ascii'))
    certs = [pk / 'Certs' / n for n in sorted(data['certificates'])]
    (pay / 'Certs').mkdir()
    for c in certs:
        shutil.copyfile(c, pay / 'Certs' / c.name)
    (pay / 'Setup/Certs.reg').write_bytes(certs_reg(certs))
    shutil.copytree(pk / 'licenses', pay / 'Licenses')
    shutil.copytree(pk / 'Vulkan', pay / 'Vulkan')
    for program in ('RkControl', 'PinControl', 'VideoEncoder'):
        shutil.copytree(pk / program, pay / program)
    shutil.copytree(pk / 'DxvkSwap', pay / 'DxvkSwap')
    shutil.copytree(pk / 'D3d12Games', pay / 'D3d12Games')
    for f in RUNTIMES:                                # the download folder has the Vita's others too
        put(a.downloads / 'Runtime' / f, pay / 'Runtime' / f)
    if a.ssh_key:
        (pay / 'RemoteAccess/nova_ed25519.pub').write_text(ssh_key(a.ssh_key))
        shutil.copyfile(a.ssh_msi, pay / 'RemoteAccess' / a.ssh_msi.name)
        say('SSH: the first sign-in turns the server on for this key (local subnet only).')
    if a.wifi_profile:
        put_wifi_profile(a.wifi_profile, pay / 'Setup/WiFi/profile.xml')
    wim = work / 'NovaPayload.wim'
    wim.unlink(missing_ok=True)
    run('wimlib-imagex', 'capture', pay, wim, 'NovaTools', '--compress=XPRESS', stdout=subprocess.DEVNULL)
    count = {s: sum(1 for p in data['packages'] if p['stage'] == s) for s in STAGE_FOLDER}
    say('Stage ready: driver packages ' + ', '.join(f'{n} {s}' for s, n in count.items())
        + f'; NovaPayload.wim {wim.stat().st_size // MiB} MiB')


# ------------------------------------------------------------------- card --

def firmware_entry(fw):
    """The image's one GPT entry, "uboot": (type GUID, unique GUID, attributes)."""
    with open(fw, 'rb') as f:
        f.seek(SECTOR)
        head = f.read(SECTOR)
        if head[:8] != b'EFI PART':
            raise SystemExit(f'{fw}: no GPT')
        lba, count, size = struct.unpack_from('<QII', head, 72)
        f.seek(lba * SECTOR)
        table = f.read(count * size)
        f.seek(64 * SECTOR)
        idb = f.read(4)
        f.seek(UBOOT[0] * SECTOR)
        fit = f.read(4)
    used = [table[i:i + size] for i in range(0, len(table), size) if any(table[i:i + 16])]
    if len(used) != 1:
        raise SystemExit(f'{fw}: expected one partition, found {len(used)}')
    e = used[0]
    first, last, attr = struct.unpack_from('<QQQ', e, 32)
    name = e[56:128].decode('utf-16-le').rstrip('\0')
    if (first, last - first + 1, name) != (UBOOT[0], UBOOT[1], 'uboot'):
        raise SystemExit(f'{fw}: partition is {name} {first}+{last - first + 1}, expected uboot {UBOOT}')
    if idb != b'RKNS' or fit != b'\xd0\x0d\xfe\xed':
        raise SystemExit(f'{fw}: no idblock at sector 64 or no FIT at sector 2048 ({idb!r}, {fit!r})')
    if fw.stat().st_size > FIRMWARE_SECTORS * SECTOR:
        raise SystemExit(f'{fw}: larger than the 16 MiB kept for the firmware')
    return str(uuid.UUID(bytes_le=e[:16])), str(uuid.UUID(bytes_le=e[16:32])), attr


def store_folder(boot_wim, inf):
    listing = out('wimlib-imagex', 'dir', boot_wim, 1, f'--path={STORE}')
    found = sorted({l.strip().split('/')[5] for l in listing.splitlines() if l.strip().startswith(f'{STORE}/{inf}_')})
    if len(found) != 1:
        raise SystemExit(f'boot.wim: expected one {inf} driver store folder, found {found}')
    return found[0]


def boot_wim_hive(boot_wim, dest):
    run('wimlib-imagex', 'extract', boot_wim, 1, '/Windows/System32/config/SYSTEM', f'--dest-dir={dest}', '--no-acls',
        stdout=subprocess.DEVNULL)
    return regf.Hive((dest / 'SYSTEM').read_bytes())


def update_boot_wim(boot_wim, stage, work):
    """WinPE's own start-up script and boot drivers.

    Its dwcmshc refuses the RK3588's card slot (no SoC table entry). WinPE's
    driver index, SYSTEM\\DriverDatabase, maps ACPI\\RKCPFE2C to that package,
    and the service's ImagePath points into the package's driver store folder. So
    our files in that same folder are what loads; WinPE starts with test signing
    on and ours are test-signed. The same for the eMMC's dwcsdhc and for
    rk3xgpio, which the card slot needs.
    The index also gives ACPI\\RKCPFE2D (the Wi-Fi's SDIO controller) to
    dwcmshc; ours is only for the card slot, so that ID is taken out."""
    x = work / 'pe-hive'
    hive = boot_wim_hive(boot_wim, x)
    folders = {n: store_folder(boot_wim, f'{n}.inf') for n in BOOT_DRIVERS}
    for path in ('DriverDatabase\\DeviceIds\\ACPI',
                 f"DriverDatabase\\DriverPackages\\{folders['dwcmshc']}\\Descriptors\\ACPI"):
        if hive.has(path + '\\RKCPFE2D'):
            hive.rename_last_letter(path + '\\RKCPFE2D', 'Z')
    (x / 'SYSTEM.new').write_bytes(hive.d)
    cmds = (f'add "{x / "SYSTEM.new"}" /Windows/System32/config/SYSTEM\n'
            f'add "{stage / "startnet.cmd"}" /Windows/System32/startnet.cmd\n'
            f'add "{stage / "winpe"}" /Nova\n')
    for n, folder in folders.items():
        for ext in ('sys', 'inf', 'cat'):
            cmds += f'add "{stage / "winpe" / n / n}.{ext}" "{STORE}/{folder}/{n}.{ext}"\n'
    run('wimlib-imagex', 'update', boot_wim, 1, input=cmds.encode(), stdout=subprocess.DEVNULL)
    run('wimlib-imagex', 'optimize', boot_wim, stdout=subprocess.DEVNULL)
    check_boot_wim(boot_wim, stage, work)
    say(f"WinPE: scripts and {', '.join(folders)} in boot.wim")


def embedded_signature(sys_file):
    """True when a .sys carries its own (Authenticode) signature."""
    b = sys_file.read_bytes()
    opt = struct.unpack_from('<I', b, 0x3C)[0] + 24
    return struct.unpack_from('<I', b, opt + 112 + 4 * 8 + 4)[0] > 0


def check_boot_wim(boot_wim, stage, work):
    """Every file of ours in boot.wim, and the index entries that make the
    boot drivers bind."""
    want = {'/Windows/System32/startnet.cmd': stage / 'startnet.cmd'}
    for f in (stage / 'winpe').rglob('*'):
        if f.is_file():
            want['/Nova/' + f.relative_to(stage / 'winpe').as_posix()] = f
    hive = boot_wim_hive(boot_wim, work / 'pe-check')
    for n, hw in BOOT_DRIVERS.items():
        folder = store_folder(boot_wim, f'{n}.inf')
        want[f'{STORE}/{folder}/{n}.sys'] = stage / 'winpe' / n / f'{n}.sys'
        if not embedded_signature(stage / 'winpe' / n / f'{n}.sys'):
            raise SystemExit(f'{n}.sys has no signature of its own; WinPE could not load it')
        for key in (f'DriverDatabase\\DeviceIds\\ACPI\\{hw}', f'ControlSet001\\Services\\{n}',
                    f'DriverDatabase\\DriverPackages\\{folder}\\Descriptors\\ACPI\\{hw}'):
            if not hive.has(key):
                raise SystemExit(f'boot.wim: SYSTEM has no {key}; {n} would not bind')
    if hive.has('DriverDatabase\\DeviceIds\\ACPI\\RKCPFE2D'):
        raise SystemExit('boot.wim: dwcmshc would also take the SDIO controller')
    for path, original in want.items():
        got = subprocess.check_output(['wimlib-imagex', 'extract', str(boot_wim), '1', path, '--to-stdout'],
                                      stderr=subprocess.DEVNULL)
        if got != original.read_bytes():
            raise SystemExit(f'boot.wim: {path} differs')
    run('wimlib-imagex', 'verify', boot_wim, stdout=subprocess.DEVNULL)


def winpe_files(winpe, stage, work):
    """The EFI partition's files: WinPE's boot files and boot.wim, without the
    upstream's own tools and RK3576 drivers."""
    up = json.loads(out('sfdisk', '--json', winpe))['partitiontable']['partitions']
    part = [p for p in up if p.get('name') == 'WINPE']
    if len(part) != 1:
        raise SystemExit(f'{winpe}: no WINPE partition')
    every = work / 'winpe-all'
    every.mkdir()
    run('mcopy', '-s', '-n', '-m', '-i', f'{winpe}@@{part[0]["start"] * SECTOR}', '::/*', every)
    files = work / 'esp'
    (files / 'nova-pe').mkdir(parents=True)
    for d in ('EFI', 'Boot'):
        shutil.copytree(every / d, files / d)
    (every / 'sources/boot.wim').rename(files / PE_WIM)
    # The BCD loads the WIM from the volume bootmgr came from; only the
    # folder's name changes (same length, so the hive stays valid).
    bcd = files / 'EFI/Microsoft/Boot/BCD'
    data = regf.Hive(bcd.read_bytes()).d
    old, new = '\\sources\\boot.wim'.encode('utf-16-le'), ('\\' + PE_WIM.replace('/', '\\')).encode('utf-16-le')
    if len(old) != len(new) or data.count(old) != 2:
        raise SystemExit('WinPE BCD: not the expected two paths of boot.wim')
    bcd.write_bytes(bytes(data).replace(old, new))
    for log in bcd.parent.glob('BCD.LOG*'):
        log.unlink()
    (files / 'NOVAESP.TAG').write_bytes(b'Indiedroid Nova EFI system partition\r\n')
    update_boot_wim(files / PE_WIM, stage, work)
    shutil.rmtree(every)
    return files


def make_fat(path, sectors, hidden, label, cluster, files):
    """A FAT32 volume in its own file, with every file read back."""
    with open(path, 'xb') as f:
        f.truncate(sectors * SECTOR)
    run('mformat', '-i', path, '-F', '-T', sectors, '-h', 255, '-s', 63, '-H', hidden, '-c', cluster, '-v', label, '::')
    run('mcopy', '-s', '-m', '-i', path, *sorted(files.iterdir()), '::/')
    for f in sorted(p for p in files.rglob('*') if p.is_file()):
        rel = f.relative_to(files).as_posix()
        if subprocess.check_output(['mtype', '-i', str(path), f'::/{rel}']) != f.read_bytes():
            raise SystemExit(f'{label}: {rel} reads back differently')
    run('fsck.fat', '-n', path, stdout=subprocess.DEVNULL)
    free = int(next(l for l in out('minfo', '-i', path).splitlines() if 'free clusters' in l).split('=')[1])
    say(f'{label}: checked, {free * cluster * SECTOR // MiB} MiB free')


def cmd_card(a):
    for p in (a.firmware, a.winpe, a.stage, a.windows, a.payload):
        p.resolve(strict=True)
    if a.output.exists():
        raise SystemExit(f'{a.output} exists')
    fw_type, fw_guid, fw_attr = firmware_entry(a.firmware)
    if fw_attr:
        raise SystemExit(f'{a.firmware}: the uboot partition has attributes {fw_attr:#x}, which this script does not copy')
    fw_bytes = a.firmware.stat().st_size
    ntfs_bytes = a.windows.stat().st_size
    disk_guid = str(uuid.uuid4()).upper()
    with tempfile.TemporaryDirectory(prefix='.nova-card-', dir=a.output.parent) as tmp:
        work = Path(tmp)
        say('Building the EFI (WinPE) and NOVA volumes.')
        esp_files = winpe_files(a.winpe, a.stage, work)
        nova_files = work / 'nova'
        shutil.copytree(a.stage / 'nova', nova_files)
        # Line 1: this image's disk GUID, which novagpt.exe replaces on the Nova.
        (nova_files / 'NOVAPE.TAG').write_bytes(f'{disk_guid}\r\n'.encode())
        make_fat(work / 'esp.fat', ESP[1], ESP[0], 'NOVAEFI', 8, esp_files)
        make_fat(work / 'nova.fat', NOVA[1], NOVA[0], 'NOVA', 4, nova_files)

        say('Adding the Nova files to the Windows partition.')
        ntfs = work / 'windows.ntfs'
        with open(a.windows, 'rb') as s, open(ntfs, 'xb') as n:
            n.truncate(ntfs_bytes)
            copy_extents(s.fileno(), n.fileno(), 0, ntfs_bytes, 0)
        tag = work / 'NOVAWINDOWS.TAG'
        tag.write_bytes(f'{a.label}\r\n'.encode('ascii', 'replace'))
        for name, path in (('NOVAWINDOWS.TAG', tag), ('NovaPayload.wim', a.payload)):
            run('ntfscp', ntfs, path, '/' + name)
            check_ntfs_file(ntfs, '/' + name, sha256_file(path))

        say('Assembling the image.')
        image = work / 'card.img'
        table_end = 34 * SECTOR
        with open(image, 'xb') as raw:
            raw.truncate(WINDOWS_START * SECTOR + ntfs_bytes + MiB)
            for src, first, dst in ((a.firmware, table_end, table_end), (work / 'nova.fat', 0, NOVA[0] * SECTOR),
                                    (work / 'esp.fat', 0, ESP[0] * SECTOR), (ntfs, 0, WINDOWS_START * SECTOR)):
                with open(src, 'rb') as s:
                    copy_extents(s.fileno(), raw.fileno(), first, src.stat().st_size - first, dst)
        # first-lba 34, not 2048: whenever Windows 26100+ writes the table (growing C:), partmgr.sys puts the entries
        # at sector 2 but writes 'first usable - 32' as their place, so 2048 leaves a primary table that points at 2016.
        layout = (f'label: gpt\nlabel-id: {disk_guid}\nunit: sectors\nfirst-lba: 34\ntable-length: 128\n\n'
                  f'start={UBOOT[0]}, size={UBOOT[1]}, type={fw_type}, uuid={fw_guid}, name="uboot"\n'
                  f'start={NOVA[0]}, size={NOVA[1]}, type={TYPE_DATA}, name="NOVA"\n'
                  f'start={ESP[0]}, size={ESP[1]}, type={TYPE_ESP}, name="Nova EFI"\n'
                  f'start={MSR[0]}, size={MSR[1]}, type={TYPE_MSR}, name="Microsoft Reserved"\n'
                  f'start={WINDOWS_START}, size={ntfs_bytes // SECTOR}, type={TYPE_DATA}, name="Windows"\n')
        run('sfdisk', '--no-reread', '--no-tell-kernel', '--wipe', 'never', '--wipe-partitions', 'never', image,
            input=layout.encode(), stdout=subprocess.DEVNULL)
        with open(image, 'rb') as raw:
            with open(a.firmware, 'rb') as fw:
                compare(fw, table_end, raw, table_end, fw_bytes - table_end, 'firmware')
            raw.seek(fw_bytes)
            if any(raw.read(FIRMWARE_SECTORS * SECTOR - fw_bytes)):
                raise SystemExit('the rest of the firmware area is not empty')
            for src, at in ((work / 'nova.fat', NOVA[0]), (work / 'esp.fat', ESP[0]), (ntfs, WINDOWS_START)):
                with open(src, 'rb') as s:
                    compare(s, 0, raw, at * SECTOR, src.stat().st_size, src.name)
        image.replace(a.output)
    say('Checksum.')
    digest = sha256_file(a.output)
    a.output.with_name(a.output.name + '.sha256').write_text(f'{digest}  {a.output.name}\n')
    say(f'Built {a.output} ({a.output.stat().st_size // MiB} MiB) sha256 {digest}')


# ----------------------------------------------------------------- verify --

def cmd_verify(a):
    """Read a finished image back, without mounting it."""
    img = a.image
    run('sfdisk', '--verify', img, stdout=subprocess.DEVNULL)
    text = out('sgdisk', '--verify', img, stderr=subprocess.STDOUT)
    if 'No problems found' not in text:
        raise SystemExit(f'sgdisk: {text}')
    t = json.loads(out('sfdisk', '--json', img))['partitiontable']
    parts = t['partitions']
    got = [(p['name'], p['start'], p['size'], p['type']) for p in parts]
    fw_type, fw_guid, _ = firmware_entry(a.firmware)
    size = img.stat().st_size // SECTOR
    want = [('uboot', *UBOOT, fw_type.upper()), ('NOVA', *NOVA, TYPE_DATA), ('Nova EFI', *ESP, TYPE_ESP),
            ('Microsoft Reserved', *MSR, TYPE_MSR), ('Windows', WINDOWS_START, size - WINDOWS_START - 2048, TYPE_DATA)]
    if got != want or parts[0]['uuid'].lower() != fw_guid.lower():
        raise SystemExit(f'partitions: {parts}')
    if any(p['start'] % 2048 for p in parts):
        raise SystemExit('a partition is not 1 MiB aligned')
    with open(img, 'rb') as f, open(a.firmware, 'rb') as fw:
        f.seek(SECTOR)
        lba, count, esize = struct.unpack_from('<QII', f.read(SECTOR), 72)
        end = lba + count * esize // SECTOR
        f.seek(SECTOR)
        if struct.unpack_from('<Q', f.read(SECTOR), 40)[0] != 34 or lba != 2:
            raise SystemExit('the GPT must have its entries at sector 2 and its first usable sector at 34')
        if end > 34:
            raise SystemExit('the GPT is longer than sectors 0-33')
        compare(fw, 34 * SECTOR, f, 34 * SECTOR, a.firmware.stat().st_size - 34 * SECTOR, 'firmware')
    say(f'GPT: {len(parts)} partitions, entries in sectors {lba}-{end - 1}; firmware bytes equal')
    with tempfile.TemporaryDirectory(prefix='.nova-verify-', dir=img.parent) as tmp:
        work = Path(tmp)
        vols = {}
        for p in parts[1:]:
            v = work / p['name'].replace(' ', '-')
            with open(img, 'rb') as s, open(v, 'xb') as d:
                copy_extents(s.fileno(), d.fileno(), p['start'] * SECTOR, p['size'] * SECTOR, 0)
                d.truncate(p['size'] * SECTOR)
            vols[p['name']] = v
        for n in ('NOVA', 'Nova EFI'):
            run('fsck.fat', '-n', vols[n], stdout=subprocess.DEVNULL)
        tag = out('mtype', '-i', vols['NOVA'], '::/NOVAPE.TAG').strip()
        if tag != t['id'].upper():
            raise SystemExit(f'NOVAPE.TAG has {tag}, the disk is {t["id"]}')
        for f in ('deploy-nova.cmd', 'nova-letters.cmd', 'nova-rescue.cmd', 'Nova-Build.txt'):
            raw = subprocess.check_output(['mtype', '-i', str(vols['NOVA']), f'::/{f}'])
            if not raw or raw.count(b'\n') != raw.count(b'\r\n'):
                raise SystemExit(f'NOVA: {f} is not CRLF')
        listing = out('mdir', '-/', '-b', '-i', vols['Nova EFI'], '::/').lower().split('\n')
        for f in ('EFI/Boot/bootaa64.efi', 'EFI/Microsoft/Boot/BCD', 'Boot/boot.sdi', PE_WIM, 'NOVAESP.TAG'):
            if f'::/{f}'.lower() not in listing:
                raise SystemExit(f'EFI partition: {f} is missing')
        if any('bootmgfw.efi' in l or l.startswith('::/sources') for l in listing):
            raise SystemExit('EFI partition: the firmware would take this for a Windows')
        wim = work / 'boot.wim'
        run('mcopy', '-i', vols['Nova EFI'], f'::/{PE_WIM}', wim)
        check_boot_wim(wim, a.stage, work)
        say(f"FAT volumes and boot.wim as staged; WinPE has {', '.join(BOOT_DRIVERS)}")
        ntfs = vols['Windows']
        fix = subprocess.run(['ntfsfix', '-n', str(ntfs)], capture_output=True, text=True)
        if fix.returncode:
            raise SystemExit(f'ntfsfix -n: {fix.stdout}{fix.stderr}')
        root = out('ntfsls', ntfs).split('\n')
        compact = 'install.wim' in root
        for f in ('NOVAWINDOWS.TAG', 'NovaPayload.wim') + (() if compact else ('Windows', 'Users', 'Program Files')):
            if f not in root:
                raise SystemExit(f'NTFS: {f} is missing')
        need = ('config/SYSTEM', 'config/SOFTWARE', 'winload.efi', 'ntoskrnl.exe', 'drivers/sdstor.sys', 'drivers/sdport.sys')
        if compact:
            win = work / 'install.wim'
            with open(win, 'wb') as o:
                run('ntfscat', ntfs, '/install.wim', stdout=o)
            run('wimlib-imagex', 'verify', win, stdout=subprocess.DEVNULL)
            images = wim_images(win)
            have = set(out('wimlib-imagex', 'dir', win, 1).lower().split('\n'))
            if len(images) != 1 or any(f'/windows/system32/{f}'.lower() not in have for f in need):
                raise SystemExit(f'install.wim is not one complete Windows: {images}')
            say(f"install.wim verified: {images[0]['name']} {images[0].get('build')}, unpacked compact on the first start")
            win.unlink()
        for f in () if compact else need:
            if not subprocess.run(['ntfscat', str(ntfs), f'/Windows/System32/{f}'], stdout=subprocess.PIPE).stdout:
                raise SystemExit(f'NTFS: {f} is empty or missing')
        pay = work / 'payload.wim'
        with open(pay, 'wb') as o:
            run('ntfscat', ntfs, '/NovaPayload.wim', stdout=o)
        run('wimlib-imagex', 'verify', pay, stdout=subprocess.DEVNULL)
        have = set(out('wimlib-imagex', 'dir', pay, 1).split('\n'))
        staged = ['/' + f.relative_to(a.stage / 'payload').as_posix() for f in (a.stage / 'payload').rglob('*') if f.is_file()]
        missing = [f for f in staged + [f'/Drivers/Offline/{n}/{n}.sys' for n in BOOT_DRIVERS] if f not in have]
        if missing:
            raise SystemExit(f'payload: missing {missing}')
        say(f"NTFS clean; payload has {len(staged)} files, {', '.join(BOOT_DRIVERS)} among the offline drivers")
    say('Verified.')


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest='step', required=True)
    w = sub.add_parser('windows')
    w.add_argument('--iso', type=Path, required=True)
    w.add_argument('--edition', default='Windows 11 Home')
    w.add_argument('--size', dest='size_bytes', type=size_arg, default='28G')
    w.add_argument('--work', type=Path, required=True)
    w.add_argument('--any-build', action='store_true')
    w.add_argument('--compact', action='store_true')
    e = sub.add_parser('editions')
    e.add_argument('--iso', type=Path, required=True)
    e.add_argument('--work', type=Path, required=True)
    s = sub.add_parser('stage')
    s.add_argument('--packages', type=Path, required=True)
    s.add_argument('--downloads', type=Path, required=True)
    s.add_argument('--firmware', type=Path, required=True)
    s.add_argument('--stage', type=Path, required=True)
    s.add_argument('--work', type=Path, required=True)
    s.add_argument('--timezone', default='UTC')
    s.add_argument('--kd', action='store_true')
    s.add_argument('--ssh-key', type=Path)
    s.add_argument('--ssh-msi', type=Path)
    s.add_argument('--wifi-profile', type=Path)
    s.add_argument('--board', type=Path)
    s.add_argument('--board-packages', type=Path)
    c = sub.add_parser('card')
    c.add_argument('--firmware', type=Path, required=True)
    c.add_argument('--winpe', type=Path, required=True)
    c.add_argument('--stage', type=Path, required=True)
    c.add_argument('--windows', type=Path, required=True)
    c.add_argument('--payload', type=Path, required=True)
    c.add_argument('--label', default='Indiedroid Nova Windows')
    c.add_argument('--output', type=Path, required=True)
    v = sub.add_parser('verify')
    v.add_argument('--image', type=Path, required=True)
    v.add_argument('--firmware', type=Path, required=True)
    v.add_argument('--stage', type=Path, required=True)
    a = p.parse_args()
    {'editions': cmd_editions, 'windows': cmd_windows, 'stage': cmd_stage, 'card': cmd_card, 'verify': cmd_verify}[a.step](a)


if __name__ == '__main__':
    main()
