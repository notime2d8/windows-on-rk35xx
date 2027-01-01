#!/usr/bin/env bash
# SPDX-License-Identifier: BSD-2-Clause-Patent
# Copyright (c) 2026, Notime2d8
#
# Build a Windows 11 TEST image for the ameriDroid Indiedroid Nova (RK3588S),
# or for the ODROID-M2 (../build.sh odroid-m2).
# The same image file goes on a microSD card or an eMMC module. See README.md.
#
#   1. Put a Windows 11 26H2 ARM64 .iso or .esd in nova/iso/ (exactly one).
#   2. ./build.sh nova
#
# Options:
#   --firmware release|debug|FILE   the UEFI firmware (default release):
#                      firmware/nova-RELEASE.img, firmware/nova-DEBUG.img (logs
#                      on the debug UART at 1500000 baud), or any
#                      RK3588_NOR_FLASH.img of the Nova. The release one is
#                      downloaded when it is not there
#   --windows FILE     Windows 11 26H2 ARM64 .iso, .esd or .wim (default: the
#                      only one in iso/)
#   --any-build        allow a Windows build other than 26H2 (26300)
#   --edition NAME     Windows edition (default "Windows 11 Home")
#   --list-editions    list the editions in the file and stop
#   --size SIZE        image size, default 28G: fits 32 GB cards and 32 GB eMMC
#                      modules. The first start grows C: to the real disk
#   --kd               kernel debugger on, over the debug UART (1500000 baud)
#   --ssh-key FILE     turn on an SSH server at the first sign-in for this
#                      ed25519 public key (local subnet only)
#   --wifi-profile FILE  Wi-Fi profile exported on Windows with
#                      netsh wlan export profile name=NAME key=clear; the image
#                      then holds that password
#   --compact          Windows' files stay compressed on the disk (more free
#                      space). The Nova unpacks them itself on the first
#                      start, which takes longer
#   --timezone NAME    Windows time zone name (default: this PC's for the US
#                      zones, otherwise UTC)
#   --from-source      build the firmware from edk2-rk3588 instead; fetches
#                      only that project
#   --keep             keep the work folder; the next build takes the unpacked Windows
#                      from there when edition, size and file are the same
#   --output FILE      default Nova-Windows11Home-<build>-<date>.img in
#                      out/nova
#
# IMAGE_ASSETS=<folder> takes downloads from that folder first, by the file
# name at the end of each URL (still checked against config/assets.conf).
set -euo pipefail

here=$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)
# Another RK3588 board (../build.sh sets it): this builder with the profile and extra drivers of its folder.
board=${NOVA_BOARD:-nova}
profile=$here/../$board
device=indiedroid-nova edk2_flags="-D HEADER_APPS_ON=TRUE -D CPU_SCALING=1" prefix=Nova
if [ "$board" = odroid-m2 ]; then device=odroid-m2 edk2_flags="-D CPU_SCALING=1" prefix=OdroidM2; fi
. "$here/../common/lib.sh"
packages=$here/packages

firmware=release windows= edition="Windows 11 Home" size=28G ssh_key= wifi_profile= kd= any_build= compact= from_source=0 keep=0 list=0 output=
case "$(readlink -f /etc/localtime)" in
    */America/Chicago) timezone="Central Standard Time" ;;
    */America/New_York) timezone="Eastern Standard Time" ;;
    */America/Denver) timezone="Mountain Standard Time" ;;
    */America/Los_Angeles) timezone="Pacific Standard Time" ;;
    *) timezone=UTC ;;
esac
while [ $# -gt 0 ]; do
    case "$1" in
        --firmware) firmware=$2; shift 2 ;;
        --windows) windows=$(readlink -m "$2"); shift 2 ;;
        --edition) edition=$2; shift 2 ;;
        --list-editions) list=1; shift ;;
        --size) size=$2; shift 2 ;;
        --kd) kd=--kd; shift ;;
        --compact) compact=--compact; shift ;;
        --any-build) any_build=--any-build; shift ;;
        --ssh-key) ssh_key=$(readlink -m "$2"); shift 2 ;;
        --wifi-profile) wifi_profile=$(readlink -m "$2"); shift 2 ;;
        --timezone) timezone=$2; shift 2 ;;
        --from-source) from_source=1; shift ;;
        --keep) keep=1; shift ;;
        --output) output=$(readlink -m "$2"); shift 2 ;;
        -h|--help) sed -n '5,44p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "Unknown option: $1 (see ./build.sh nova --help)" >&2; exit 2 ;;
    esac
done
for f in "$ssh_key" "$wifi_profile"; do [ -z "$f" ] || [ -f "$f" ] || die "no file $f"; done
case "$firmware" in
    release) firmware=$profile/firmware/$board-RELEASE.img ;;
    debug) firmware=$profile/firmware/$board-DEBUG.img ;;
    *) firmware=$(readlink -m "$firmware") ;;
esac

need_tools mdir ntfsls ntfsfix
py() { python3 -B "$here/scripts/nova_image.py" "$@"; }

[ -n "$windows" ] || windows=$(find_windows "Windows 11 26H2 ARM64")
windows=$(readlink -f "$windows")
[ -f "$windows" ] || die "no file $windows"
mkdir -p "$dl" "$work" "$out"
[ -z "$output" ] || mkdir -p "$(dirname "$output")"
if [ $list -eq 1 ]; then py editions --iso "$windows" --work "$work"; exit 0; fi
space_note

step "Pinned downloads."
winpe_xz=$(fetch woa-rk3576-winpe-0.8.0.img.xz)
fetch Runtime/vc_redist.arm64.exe >/dev/null
fetch Runtime/vc_redist.x64.exe >/dev/null
ssh_msi=
[ -z "$ssh_key" ] || ssh_msi=$(fetch RemoteAccess/OpenSSH-ARM64-v10.4.0.0.msi)
xz -dkc "$winpe_xz" > "$work/winpe.img"

# The firmware and the driver packages: the ones built here, else this
# project's release files. The chip makers' firmware files are not in those.
if [ $from_source -eq 1 ]; then
    step "Building the firmware from edk2-rk3588 (about 10 minutes)."
    edk2=$(source_tree edk2-rk3588)
    git -C "$edk2" submodule update -q --init --recursive --depth=1
    ( cd "$edk2" && ./build.sh -d "$device" -r RELEASE --tfa-flags "E=0" \
        --edk2-flags "$edk2_flags" )
    firmware=$edk2/RK3588_NOR_FLASH.img
elif [ "$firmware" = "$profile/firmware/$board-RELEASE.img" ] && [ ! -f "$firmware" ]; then
    fw_xz=$(fetch $prefix-firmware.img.xz)
    firmware=$work/$board-RELEASE.img
    xz -dkc "$fw_xz" > "$firmware"
fi
[ -f "$firmware" ] || die "no file $firmware (--from-source builds it)"
if [ ! -f "$packages/packages.json" ]; then
    pk_tar=$(fetch nova-packages.tar.xz)
    packages=$work/packages
    rm -rf "$packages"
    mkdir -p "$packages"
    tar -xJf "$pk_tar" -C "$packages"
    while read -r name _; do
        f=$(fetch "$name")
        cp "$f" "$packages/${name#packages/}"
    done < <(command grep '^packages/' "$here/config/assets.conf")
fi
board_arg=()
if [ "$board" != nova ]; then
    own=$profile/packages
    if [ ! -d "$own" ]; then
        own=$work/$board-packages
        rm -rf "$own"
        mkdir -p "$own"
        tar -xJf "$(fetch $prefix-packages.tar.xz)" -C "$own"
    fi
    board_arg=(--board "$profile" --board-packages "$own")
fi

stamp="$windows|$(stat -c '%s %Y' "$windows")|$edition|$size|$compact"
if [ -f "$work/windows.ntfs" ] && [ "$(cat "$work/windows.stamp" 2>/dev/null)" = "$stamp" ]; then
    step "Windows partition: taken from work/ (--keep)."
else
    step "Windows partition from $(basename "$windows") ($edition)."
    rm -f "$work/windows.stamp"
    py windows --iso "$windows" --edition "$edition" --size "$size" --work "$work" $any_build $compact
    echo "$stamp" > "$work/windows.stamp"
fi
build=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["build"])' "$work/windows.json")

step "Deployment files."
py stage --packages "$packages" --downloads "$dl" --firmware "$firmware" --stage "$work/stage" --work "$work" \
    --timezone "$timezone" $kd ${ssh_key:+--ssh-key "$ssh_key" --ssh-msi "$ssh_msi"} \
    ${wifi_profile:+--wifi-profile "$wifi_profile"} "${board_arg[@]}"

[ -n "$output" ] || output=$out/$prefix-$(echo "$edition" | tr -cd 'A-Za-z0-9')-$build-$(date +%Y%m%d).img
step "Image."
rm -f "$output" "$output.sha256"
py card --firmware "$firmware" --winpe "$work/winpe.img" --stage "$work/stage" --windows "$work/windows.ntfs" \
    --payload "$work/NovaPayload.wim" --label "$edition $build, built $(date +%Y-%m-%d), $prefix TEST image" --output "$output"
step "Reading it back."
py verify --image "$output" --firmware "$firmware" --stage "$work/stage"
[ $keep -eq 1 ] || rm -rf "$work"

cat <<EOF

Done: $output
Write it to the whole microSD card or eMMC module, then see $board/README.md.
EOF
