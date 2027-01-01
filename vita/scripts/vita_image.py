#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-2-Clause-Patent
"""Build an RG Vita Pro Windows 11 deployment card image on Linux.

The card holds, from the start:

  0 - 32 MiB   the UEFI firmware (U-Boot SPL, TF-A, EDK2), with the card's GPT
  WINPE        FAT32: upstream woa-rk3576's WinPE with our start-up script and
               the deployment files (drivers, graphics, tools, deploy script)
  Windows EFI  FAT32, empty but for VITAESP.TAG; the deployment writes the
               boot files
  MSR          Microsoft reserved
  Windows      NTFS: Windows already applied from the ISO (wimlib), the apps
               package VitaApps.wim and the tags the deployment checks

On the Vita, the firmware boots WinPE, WinPE runs deploy-vita-sd.cmd, which
stages the drivers, apps and settings into the applied Windows (about 4
minutes) and makes the card boot Windows. Windows setup then finishes on the
Vita.

Steps (build.sh runs them in this order; each can run on its own):

  windows   ISO -> windows.ntfs (the Windows partition's NTFS volume)
  stage     packages + image/ scripts -> stage/ (the WinPE volume's own files)
  apps      apps/payload + downloaded apps -> VitaApps.wim
  card      firmware + upstream WinPE + stage + windows.ntfs -> card image

Needs: wimlib-imagex (with NTFS-3G), 7z, mtools, sfdisk, sgdisk, mkntfs,
ntfscp, ntfscat, fsck.fat.
"""

import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import uuid

REPO = Path(__file__).resolve().parents[1]
COMMON = REPO.parent / 'common'                                # what both boards' builders share
sys.path.insert(0, str(COMMON))
from image_common import (  # noqa: E402
    MiB, SECTOR, cmd_editions, compare, copy_extents, copy_tree, find_install_image, make_ntfs, out, pick_edition, put_ssh,
    put_wifi_profile, root_attributes, run, say, sha256_file, size_arg, ssh_key, wim_images)

# The card's partitions (sectors). The deployment finds them by number
# (2 = EFI as S:, 4 = Windows as W:) and by their tag files.
FIRMWARE_END = 65536                       # 32 MiB: SPL, FIT and the UEFI variables
WINPE = (65536, 1064927)                   # 520 MiB, as upstream's WinPE image
ESP = (1130496, 245760)                    # 120 MiB, 1 MiB aligned
MSR = (ESP[0] + ESP[1], 32768)             # 16 MiB
WINDOWS_START = MSR[0] + MSR[1]
TYPE_DATA = 'EBD0A0A2-B9E5-4433-87C0-68B6B72699C7'
TYPE_ESP = 'C12A7328-F81F-11D2-BA4B-00A0C93EC93B'
TYPE_MSR = 'E3C9E316-0B5C-4DB8-817D-F92DF00215AE'

TAGS = {
    'VITAPE.TAG': b'Vita Pro SD Windows deployment environment\n',
    'VITAESP.TAG': b'RG Vita Pro EFI system partition\r\n',
    'VitaPreApplied.tag': b'Windows applied on the build PC with wimlib\r\n',
}


# ---------------------------------------------------------------- windows --

def cmd_windows(a):
    work = a.work
    work.mkdir(parents=True, exist_ok=True)
    wim = find_install_image(a.iso, work)
    image = pick_edition(wim_images(wim), a.edition, a.iso)
    build = image.get('build', '')
    if not build.startswith('22631'):
        print(f"Warning: build {build}. The Vita Pro needs 23H2 (22631): RK3576 is ARMv8.0 and 24H2 "
              "and later need ARMv8.1 instructions.", file=sys.stderr)
        if not a.any_build:
            raise SystemExit('Stopping. Use a 23H2 ISO, or pass --any-build to try anyway.')
    size = a.size_bytes - WINDOWS_START * SECTOR - MiB
    size -= size % MiB
    ntfs = work / 'windows.ntfs'
    say(f"Applying {image['name']} ({build}) to the Windows partition ({size // MiB} MiB); "
        'about 2 to 5 minutes.')
    make_ntfs(ntfs, size, 'VITAWINDOWS', WINDOWS_START)
    run('wimlib-imagex', 'apply', wim, image['index'], ntfs)
    root_attributes(ntfs)
    (work / 'windows.json').write_text(json.dumps({'name': image['name'], 'build': build,
                                                    'bytes': size}) + '\n')
    say(f'Windows partition ready: {ntfs}')


# ------------------------------------------------------------------ stage --

# Repository file -> path on the WinPE volume.
IMAGE_FILES = {
    'image/deploy-vita-sd.cmd': 'deploy-vita-sd.cmd',
    'image/VitaDisplay/EnableSetupDisplay.cmd': 'VitaDisplay/EnableSetupDisplay.cmd',
    'image/VitaHardware/StageHardware.cmd': 'VitaHardware/StageHardware.cmd',
    'image/VitaHardware/VitaHardwareSetup.cmd': 'VitaHardware/VitaHardwareSetup.cmd',
    'image/VitaHardware/unattend.xml': 'VitaHardware/unattend.xml',
    'image/VitaHardware/RemoveApps.txt': 'VitaHardware/RemoveApps.txt',
}


def cmd_stage(a):
    """Lay out the WinPE volume's own files in a.stage."""
    pk = a.packages
    stage = a.stage
    if stage.exists():
        shutil.rmtree(stage)
    stage.mkdir(parents=True)
    for src, dst in IMAGE_FILES.items():
        t = stage / dst
        t.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(REPO / src, t)
    copy_tree(REPO / 'image/VitaTools', stage / 'VitaTools')
    copy_tree(COMMON / 'tune', stage / 'VitaTools/Tune')
    put_ssh(stage / 'VitaTools/RemoteAccess', 'Vita', 'RG Vita Pro', 'C:\\VitaTools\\VitaSsh')
    # Packages: VitaHardware/{Drivers,Services,Certs,VitaRotate.exe,novagpt.exe} and the
    # graphics package.
    hw = pk / 'VitaHardware'
    for need in ('Drivers', 'Certs', 'VitaRotate.exe'):
        if not (hw / need).exists():
            raise SystemExit(f'{hw / need} is missing: run the fetch step (or --from-source) first.')
    copy_tree(hw, stage / 'VitaHardware')
    shutil.copyfile(pk / 'Graphics.wim', stage / 'VitaDisplay/Graphics.wim')
    if a.ssh_key:
        (stage / 'VitaTools/RemoteAccess/vita_ed25519.pub').write_text(ssh_key(a.ssh_key))
        if a.ssh_msi:
            shutil.copyfile(a.ssh_msi, stage / 'VitaTools/RemoteAccess' / a.ssh_msi.name)
        say('SSH: the first sign-in turns on OpenSSH Server for this key (local subnet only).')
    if a.wifi_profile:
        put_wifi_profile(a.wifi_profile, stage / 'VitaTools/Setup/WiFi/profile.xml')
    if a.keep_defender:
        (stage / 'VitaKeepDefender.tag').write_bytes(b'build.sh --keep-defender\r\n')
    say(f"Windows Defender: {'on' if a.keep_defender else 'off (--keep-defender leaves it on)'}.")
    (stage / 'VITAPE.TAG').write_bytes(TAGS['VITAPE.TAG'])
    if a.note:
        shutil.copyfile(a.note, stage / 'VitaPro-Build.txt')
    files = [f for f in stage.rglob('*') if f.is_file()]
    say(f'Stage ready: {len(files)} files, {sum(f.stat().st_size for f in files) // MiB} MiB in {stage}')


# ------------------------------------------------------------------- apps --

def cmd_apps(a):
    """VitaApps.wim: the first-start scripts, VitaControl and the apps."""
    with tempfile.TemporaryDirectory(prefix='.vita-apps-', dir=a.output.parent) as tmp:
        payload = Path(tmp) / 'payload'
        copy_tree(REPO / 'apps/payload', payload)
        copy_tree(COMMON / 'setup', payload)
        shutil.copyfile(REPO / 'image/VitaTools/Setup/Vita-FirstLogon.ps1', payload / 'Vita-FirstLogon.ps1')
        (payload / 'VitaControl').mkdir()
        shutil.copyfile(a.packages / 'VitaControl.exe', payload / 'VitaControl/VitaControl.exe')
        # DXVK's 32-bit d3d9.dll and d3d8.dll, which VitaControl puts in SysWOW64.
        if (a.packages / 'VitaControl-d3d9').is_dir():
            copy_tree(a.packages / 'VitaControl-d3d9', payload / 'VitaControl/d3d9')
        # DXVK's 32-bit d3d11.dll, dxgi.dll and d3d10core.dll, which VitaControl 1.0.53+ puts beside a game.
        if (a.packages / 'VitaControl-d3d11').is_dir():
            copy_tree(a.packages / 'VitaControl-d3d11', payload / 'VitaControl/d3d11')
        for d in ('Apps', 'Runtime'):
            src = a.downloads / d
            if src.is_dir():
                copy_tree(src, payload / d)
        if a.output.exists():
            a.output.unlink()
        run('wimlib-imagex', 'capture', payload, a.output, 'VitaApps', '--compress=LZX',
            stdout=subprocess.DEVNULL)
    say(f'Apps package ready: {a.output} ({a.output.stat().st_size // MiB} MiB)')


# ------------------------------------------------------------------- card --

def fat_files(image_at, dest):
    """Copy every file of a FAT volume (mtools image@@offset) into dest."""
    dest.mkdir(parents=True)
    run('mcopy', '-s', '-n', '-m', '-i', image_at, '::/*', dest)


def update_boot_wim(boot_wim, stage, work):
    """Our start-up script, and the staged SD host driver, into WinPE's boot.wim.

    startnet.cmd looks for VITAPE.TAG and runs deploy-vita-sd.cmd from it.
    The upstream WinPE's dwcmshc cannot run the card once the firmware offers
    UHS-I (the default): WinPE then sees no disk. The newer driver's files
    replace the old ones in the same driver store folder, so the service and
    its Parameters stay as they are; WinPE boots with test signing on.
    """
    cmds = f'add "{REPO / "image/winpe/startnet.cmd"}" /Windows/System32/startnet.cmd\n'
    listing = out('wimlib-imagex', 'dir', boot_wim, 1,
                  '--path=/Windows/System32/DriverStore/FileRepository')
    folders = sorted({line.strip().split('/')[5] for line in listing.splitlines()
                      if line.strip().startswith('/Windows/System32/DriverStore/FileRepository/dwcmshc.inf_')})
    if len(folders) != 1:
        raise SystemExit(f'boot.wim: expected one dwcmshc driver store folder, found {folders}')
    src = stage / 'VitaHardware/Drivers/dwcmshc'
    dest = f'/Windows/System32/DriverStore/FileRepository/{folders[0]}'
    for name in ('dwcmshc.sys', 'dwcmshc.inf', 'dwcmshc.cat'):
        cmds += f'add "{src / name}" "{dest}/{name}"\n'
    run('wimlib-imagex', 'update', boot_wim, 1, input=cmds.encode(), stdout=subprocess.DEVNULL)
    run('wimlib-imagex', 'optimize', boot_wim, stdout=subprocess.DEVNULL)
    check = work / 'boot-check'
    run('wimlib-imagex', 'extract', boot_wim, 1, '/Windows/System32/startnet.cmd', dest + '/dwcmshc.sys',
        f'--dest-dir={check}', '--no-acls', stdout=subprocess.DEVNULL)
    if (check / 'startnet.cmd').read_bytes() != (REPO / 'image/winpe/startnet.cmd').read_bytes() or \
            (check / 'dwcmshc.sys').read_bytes() != (src / 'dwcmshc.sys').read_bytes():
        raise SystemExit('boot.wim readback mismatch')
    say(f'WinPE: start-up script and SD driver ({folders[0]}) updated in boot.wim')


def make_fat(image, offset_sectors, size_sectors, label, cluster, files_from):
    at = f'{image}@@{offset_sectors * SECTOR}'
    run('mformat', '-i', at, '-F', '-T', size_sectors, '-h', 255, '-s', 63, '-H', offset_sectors,
        '-c', cluster, '-v', label, '::')
    if files_from:
        run('mcopy', '-s', '-m', '-i', at, *sorted(files_from.iterdir()), '::/')
    return at


def cmd_card(a):
    for p in (a.firmware, a.winpe, a.stage, a.windows, a.apps):
        p.resolve(strict=True)
    if a.output.exists():
        raise SystemExit(f'{a.output} exists')
    if a.firmware.stat().st_size != FIRMWARE_END * SECTOR:
        raise SystemExit(f'{a.firmware}: the firmware image must be {FIRMWARE_END * SECTOR} bytes')
    ntfs_bytes = a.windows.stat().st_size
    card_bytes = (WINDOWS_START * SECTOR + ntfs_bytes + MiB)
    win = (WINDOWS_START, ntfs_bytes // SECTOR)
    with tempfile.TemporaryDirectory(prefix='.vita-card-', dir=a.output.parent) as tmp:
        work = Path(tmp)
        # WinPE: upstream's files + the stage, boot.wim updated.
        say('Building the WinPE volume from upstream woa-rk3576 WinPE.')
        up = json.loads(out('sfdisk', '--json', a.winpe))['partitiontable']['partitions']
        upe = [p for p in up if p.get('name') == 'WINPE']
        if len(upe) != 1:
            raise SystemExit(f'{a.winpe}: no WINPE partition')
        files = work / 'winpe'
        fat_files(f'{a.winpe}@@{upe[0]["start"] * SECTOR}', files)
        copy_tree(a.stage, files)
        disk_guid = str(uuid.uuid4()).upper()
        if (files / 'VitaHardware/novagpt.exe').is_file():  # the deployment gives the disk IDs of its own
            (files / 'VitaImageId.txt').write_bytes(f'{disk_guid}\r\n'.encode())
        update_boot_wim(files / 'sources/boot.wim', a.stage, work)
        region = work / 'region.img'
        with open(region, 'xb') as r:
            r.truncate((WINDOWS_START - WINPE[0]) * SECTOR)
        pe_at = make_fat(region, 0, WINPE[1], 'WINPE', 8, None)
        # mformat takes the hidden-sector count from -H; the volume itself
        # starts at offset 0 of the region file.
        run('mcopy', '-s', '-m', '-i', pe_at, *sorted(files.iterdir()), '::/')
        for f in sorted(p for p in files.rglob('*') if p.is_file()):
            rel = f.relative_to(files).as_posix()
            if subprocess.check_output(['mtype', '-i', pe_at, f'::/{rel}']) != f.read_bytes():
                raise SystemExit(f'WinPE readback mismatch: {rel}')
        esp_dir = work / 'esp'
        esp_dir.mkdir()
        (esp_dir / 'VITAESP.TAG').write_bytes(TAGS['VITAESP.TAG'])
        esp_off = ESP[0] - WINPE[0]
        run('mformat', '-i', f'{region}@@{esp_off * SECTOR}', '-F', '-T', ESP[1], '-h', 255, '-s', 63,
            '-H', ESP[0], '-c', 1, '-v', 'VITAESP', '::')
        run('mcopy', '-i', f'{region}@@{esp_off * SECTOR}', esp_dir / 'VITAESP.TAG', '::/')
        for name, part in (('WinPE', WINPE), ('EFI', ESP)):
            vol = work / f'{name}.fat'
            with open(region, 'rb') as r, open(vol, 'xb') as v:
                copy_extents(r.fileno(), v.fileno(), (part[0] - WINPE[0]) * SECTOR, part[1] * SECTOR, 0)
                v.truncate(part[1] * SECTOR)
            run('fsck.fat', '-n', vol, stdout=subprocess.DEVNULL)
            vol.unlink()
        free = out('minfo', '-i', pe_at)
        say('WinPE volume checked; ' + next(l.strip() for l in free.splitlines() if 'free clusters' in l))

        # Windows: the applied NTFS volume plus the files the deployment reads.
        say('Copying the Windows partition.')
        ntfs = work / 'windows.ntfs'
        with open(a.windows, 'rb') as s, open(ntfs, 'xb') as n:
            n.truncate(ntfs_bytes)
            copy_extents(s.fileno(), n.fileno(), 0, ntfs_bytes, 0)
        tags = work / 'tags'
        tags.mkdir()
        (tags / 'VITAWINDOWS.tag').write_text(f'RG Vita Pro Windows target\r\n{a.label}\r\n')
        (tags / 'VitaPreApplied.tag').write_bytes(TAGS['VitaPreApplied.tag'])
        for name, path in (('VITAWINDOWS.tag', tags / 'VITAWINDOWS.tag'),
                           ('VitaPreApplied.tag', tags / 'VitaPreApplied.tag'),
                           ('VitaApps.wim', a.apps)):
            run('ntfscp', ntfs, path, '/' + name)
            with open(path, 'rb') as original, subprocess.Popen(['ntfscat', ntfs, '/' + name],
                                                                stdout=subprocess.PIPE) as reader:
                if (hashlib.file_digest(original, 'sha256').digest() !=
                        hashlib.file_digest(reader.stdout, 'sha256').digest()) or reader.wait():
                    raise SystemExit(f'NTFS content mismatch for {name}')

        say('Assembling the card image.')
        image = work / 'card.img'
        with open(image, 'xb') as raw, open(a.firmware, 'rb') as fw, open(region, 'rb') as r, \
                open(ntfs, 'rb') as n:
            raw.truncate(card_bytes)
            gpt_end = 34 * SECTOR
            copy_extents(fw.fileno(), raw.fileno(), gpt_end, FIRMWARE_END * SECTOR - gpt_end, gpt_end)
            copy_extents(r.fileno(), raw.fileno(), 0, (WINDOWS_START - WINPE[0]) * SECTOR, WINPE[0] * SECTOR)
            copy_extents(n.fileno(), raw.fileno(), 0, ntfs_bytes, WINDOWS_START * SECTOR)
            os.fsync(raw.fileno())
        # first-lba 34, not 2048: when Windows rewrites the table (growing C:) it puts the entries at
        # first usable LBA - 32, so 2048 moved them to LBA 2016, inside the firmware area. With 34
        # they stay at LBA 2. The partitions keep their own 1 MiB aligned starts.
        layout = (f'label: gpt\nlabel-id: {disk_guid}\nunit: sectors\nfirst-lba: 34\n\n'
                  f'start={WINPE[0]}, size={WINPE[1]}, type={TYPE_DATA}, name="WINPE"\n'
                  f'start={ESP[0]}, size={ESP[1]}, type={TYPE_ESP}, name="Windows EFI"\n'
                  f'start={MSR[0]}, size={MSR[1]}, type={TYPE_MSR}, name="Microsoft Reserved"\n'
                  f'start={win[0]}, size={win[1]}, type={TYPE_DATA}, name="Windows"\n')
        run('sfdisk', '--no-reread', '--no-tell-kernel', '--wipe', 'never', '--wipe-partitions', 'never',
            image, input=layout.encode(), stdout=subprocess.DEVNULL)
        run('sfdisk', '--verify', image, stdout=subprocess.DEVNULL)
        run('sgdisk', '--verify', image, stdout=subprocess.DEVNULL)
        with open(image, 'rb') as raw, open(a.firmware, 'rb') as fw, open(region, 'rb') as r, \
                open(ntfs, 'rb') as n:
            compare(fw, gpt_end, raw, gpt_end, FIRMWARE_END * SECTOR - gpt_end, 'firmware')
            compare(r, 0, raw, WINPE[0] * SECTOR, (WINDOWS_START - WINPE[0]) * SECTOR, 'WinPE/EFI/MSR')
            compare(n, 0, raw, WINDOWS_START * SECTOR, ntfs_bytes, 'Windows')
        image.replace(a.output)
    digest = sha256_file(a.output)
    a.output.with_name(a.output.name + '.sha256').write_text(f'{digest}  {a.output.name}\n')
    say(f'Built {a.output} ({a.output.stat().st_size // MiB} MiB) sha256 {digest}')


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest='step', required=True)
    w = sub.add_parser('windows')
    w.add_argument('--iso', type=Path, required=True)
    w.add_argument('--edition', default='Windows 11 Home')
    w.add_argument('--size', dest='size_bytes', type=size_arg, default='28G',
                   help='card image size (default 28G, fits a 32 GB card)')
    w.add_argument('--any-build', action='store_true')
    w.add_argument('--work', type=Path, required=True)
    e = sub.add_parser('editions')
    e.add_argument('--iso', type=Path, required=True)
    e.add_argument('--work', type=Path, required=True)
    s = sub.add_parser('stage')
    s.add_argument('--packages', type=Path, required=True)
    s.add_argument('--stage', type=Path, required=True)
    s.add_argument('--ssh-key', type=Path)
    s.add_argument('--ssh-msi', type=Path)
    s.add_argument('--wifi-profile', type=Path)
    s.add_argument('--keep-defender', action='store_true')
    s.add_argument('--note', type=Path)
    ap = sub.add_parser('apps')
    ap.add_argument('--packages', type=Path, required=True)
    ap.add_argument('--downloads', type=Path, required=True)
    ap.add_argument('--output', type=Path, required=True)
    c = sub.add_parser('card')
    c.add_argument('--firmware', type=Path, required=True)
    c.add_argument('--winpe', type=Path, required=True, help="upstream woa-rk3576 WinPE image (.img)")
    c.add_argument('--stage', type=Path, required=True)
    c.add_argument('--windows', type=Path, required=True, help='windows.ntfs from the windows step')
    c.add_argument('--apps', type=Path, required=True)
    c.add_argument('--label', default='RG Vita Pro Windows')
    c.add_argument('--output', type=Path, required=True)
    a = p.parse_args()
    {'editions': cmd_editions, 'windows': cmd_windows, 'stage': cmd_stage, 'apps': cmd_apps, 'card': cmd_card}[a.step](a)


if __name__ == '__main__':
    main()
