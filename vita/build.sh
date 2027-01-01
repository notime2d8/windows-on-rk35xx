#!/usr/bin/env bash
# SPDX-License-Identifier: BSD-2-Clause-Patent
#
# Build an RG Vita Pro Windows 11 SD card image.
#
#   1. Put a Windows 11 23H2 ARM64 .iso or .esd in vita/iso/ (exactly one).
#   2. ./build.sh vita
#   3. Write the image, from the folder the last line names, to a 32 GB or larger microSD card.
#
# Options:
#   --windows FILE     the Windows file, instead of the one in iso/
#   --edition NAME     Windows edition from the ISO (default "Windows 11 Home";
#                      "Windows 11 Pro" and the others the ISO lists work too)
#   --list-editions    list the editions in the ISO and stop
#   --size SIZE        card image size, default 28G (fits a 32 GB card). C:
#                      grows to the whole card at the first start
#   --from-source      build the firmware from edk2-rk3576 instead of using the
#                      release's; fetches only that project. Its setup
#                      script asks before it installs missing packages
#   --no-apps          leave the emulators and Moonlight out (drivers, graphics,
#                      VitaControl and the runtimes stay)
#   --ssh-key FILE     developer images: the first sign-in turns on OpenSSH
#                      Server for this ed25519 public key (local subnet only)
#                      and sleep is off
#   --wifi-profile FILE  a Wi-Fi profile exported on Windows with
#                      netsh wlan export profile name=NAME key=clear; the first
#                      sign-in adds it and deletes the file. The image then
#                      holds that network's password: keep it to yourself
#   --keep-defender    leave Windows Defender (virus protection) on; without this
#                      the image turns it off, for games
#   --any-build        allow a Windows build other than 23H2 (22631)
#   --keep             keep the work folder (with the Windows partition)
#
# IMAGE_ASSETS=<folder> takes downloads from that folder first, by the file
# name at the end of each URL (still checked against config/assets.conf).
set -euo pipefail

here=$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)
board=vita
. "$here/../common/lib.sh"

# Kernel commit for the board DTS headers (--from-source only).
LINUX_DTS_COMMIT=9437ee8b6cf607e883b36e44bd755968daaebd48

windows=
edition="Windows 11 Home"
size=28G
from_source=0
apps=1
ssh_key=
wifi_profile=
keep_defender=
any_build=
keep=0
list_editions=0
while [ $# -gt 0 ]; do
    case "$1" in
        --windows) windows=$(readlink -m "$2"); shift 2 ;;
        --edition) edition=$2; shift 2 ;;
        --list-editions) list_editions=1; shift ;;
        --size) size=$2; shift 2 ;;
        --from-source) from_source=1; shift ;;
        --no-apps) apps=0; shift ;;
        --ssh-key) ssh_key=$(readlink -m "$2"); shift 2 ;;
        --wifi-profile) wifi_profile=$(readlink -m "$2"); shift 2 ;;
        --keep-defender) keep_defender=--keep-defender; shift ;;
        --any-build) any_build=--any-build; shift ;;
        --keep) keep=1; shift ;;
        -h|--help) sed -n '4,35p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "Unknown option: $1 (see ./build.sh vita --help)" >&2; exit 2 ;;
    esac
done
for f in "$ssh_key" "$wifi_profile"; do [ -z "$f" ] || [ -f "$f" ] || die "no file $f"; done

need_tools

# -------------------------------------------------------------------- ISO --
mkdir -p "$dl" "$work"
[ -n "$windows" ] || windows=$(find_windows "Windows 11 23H2 ARM64")
iso=$windows
[ -f "$iso" ] || die "no file $iso"
if [ $list_editions -eq 1 ]; then
    python3 "$here/scripts/vita_image.py" editions --iso "$iso" --work "$work"
    exit 0
fi
space_note

# -------------------------------------------------------------- downloads --
step "Downloading the prebuilt parts (checked against config/assets.conf)."
winpe_xz=$(fetch woa-rk3576-winpe.img.xz)
xz -dc "$winpe_xz" > "$work/winpe.img"
packages_tar=$(fetch vita-packages.tar.xz)
packages=$work/packages
rm -rf "$packages" && mkdir -p "$packages"
tar -xJf "$packages_tar" -C "$packages"
# Realtek's Wi-Fi and Bluetooth firmware are not redistributed with the
# packages; they come from linux-firmware and Armbian at pinned commits.
cp "$(fetch realtek/rtw8852b_fw-2.bin)" "$packages/VitaHardware/Drivers/rtw89win/"
cp "$(fetch realtek/rtl8852bs_fw.bin)" "$(fetch realtek/rtl8852bs_config.bin)" "$packages/VitaHardware/Drivers/rtkh5bt/"

# The apps and runtimes for VitaApps.wim, laid out as the payload wants them.
appfiles=$work/appfiles
rm -rf "$appfiles"
while read -r name _; do
    case "$name" in
        Apps/*) [ $apps -eq 1 ] || continue ;;
        Runtime/*) ;;
        *) continue ;;
    esac
    f=$(fetch "$name")
    mkdir -p "$(dirname "$appfiles/$name")"
    cp "$f" "$appfiles/$name"
done < <(grep -Ev '^\s*(#|$)' "$here/config/assets.conf")

# --------------------------------------------------------------- firmware --
if [ $from_source -eq 1 ]; then
    step "Building the firmware from edk2-rk3576 (about 10 minutes the first time)."
    edk2=$(source_tree edk2-rk3576)
    # The board DTS needs the kernel's dt-bindings headers and Rockchip DTS
    # sources (edk2-rk3576 docs/dev/building.md); fetched once, sparse, at
    # the Linux commit the published firmware was built with.
    linux=$out/linux
    if [ ! -d "$linux/include/dt-bindings" ]; then
        rm -rf "$linux"
        git init -q "$linux"
        git -C "$linux" sparse-checkout set include/dt-bindings arch/arm64/boot/dts/rockchip include/uapi/linux
        git -C "$linux" fetch -q --depth=1 --filter=blob:none https://github.com/torvalds/linux "$LINUX_DTS_COMMIT"
        git -C "$linux" checkout -q FETCH_HEAD
    fi
    mkdir -p "$edk2/devicetree/mainline/upstream/src/arm64"
    ln -sfn "$linux/include" "$edk2/devicetree/mainline/upstream/include"
    ln -sfn "$linux/arch/arm64/boot/dts/rockchip" "$edk2/devicetree/mainline/upstream/src/arm64/rockchip"
    # VitaPro.dsc's defaults are the shipped firmware's (CPU1800RAILS rails).
    ( cd "$edk2" && scripts/setup-host.sh \
        && scripts/build-spl.sh vitapro \
        && scripts/build.sh vitapro \
        && scripts/package.sh vitapro )
    firmware=$edk2/out/VitaPro/VitaPro-sdcard.img
else
    fw_xz=$(fetch VitaPro-firmware.img.xz)
    firmware=$work/firmware.img
    xz -dkc "$fw_xz" > "$firmware"
fi

# ---------------------------------------------------------------- Windows --
step "Windows partition from $(basename "$iso") ($edition)."
python3 "$here/scripts/vita_image.py" windows --iso "$iso" --edition "$edition" --size "$size" \
    --work "$work" $any_build
build=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["build"])' "$work/windows.json")

# -------------------------------------------------- stage, apps and card --
step "Deployment files."
ssh_msi=
[ -z "$ssh_key" ] || ssh_msi=$(fetch RemoteAccess/OpenSSH-ARM64-v10.4.0.0.msi)
python3 "$here/scripts/vita_image.py" stage --packages "$packages" --stage "$work/stage" \
    ${ssh_key:+--ssh-key "$ssh_key" --ssh-msi "$ssh_msi"} \
    ${wifi_profile:+--wifi-profile "$wifi_profile"} $keep_defender
step "Apps package."
python3 "$here/scripts/vita_image.py" apps --packages "$packages" --downloads "$appfiles" --output "$work/VitaApps.wim"

name="VitaPro-$(echo "$edition" | tr -cd 'A-Za-z0-9')-$build-$(date +%Y%m%d)"
step "Card image."
rm -f "$out/$name.img" "$out/$name.img.sha256"
python3 "$here/scripts/vita_image.py" card --firmware "$firmware" --winpe "$work/winpe.img" \
    --stage "$work/stage" --windows "$work/windows.ntfs" --apps "$work/VitaApps.wim" \
    --label "$edition $build, built $(date +%Y-%m-%d) by windows-on-rk35xx" --output "$out/$name.img"
[ $keep -eq 1 ] || rm -rf "$work"

cat <<EOF

Done: $out/$name.img

Write it to the whole card (not a partition), for example:
  sudo dd if=$out/$name.img of=/dev/sdX bs=4M conv=fsync status=progress
Then put the card in the Vita's first slot (TF1) and switch it on: WinPE
stages the drivers and apps (about 4 minutes), restarts, and Windows setup
finishes on the Vita. See vita/README.md for what happens next.
EOF
