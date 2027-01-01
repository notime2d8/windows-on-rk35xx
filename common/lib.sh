# SPDX-License-Identifier: BSD-2-Clause-Patent
# Copyright (c) 2026, Notime2d8
# Sourced by vita/build.sh and nova/build.sh, which set: board, here (the board's folder).

export PATH="$PATH:/usr/local/sbin:/usr/sbin:/sbin"   # Debian leaves these out for normal users

die() { echo "error: $*" >&2; exit 1; }
step() { printf '\n[%s] %s\n' "$(date +%H:%M:%S)" "$*"; }

# root: this repository. top: the repo workspace around it, else root.
# out, dl, work: images, downloads (shared by the boards) and scratch files, in top/out. In the developers' own tree,
# where woa-rockchip is beside or above this repository, they go to woa-rockchip/out.
root=$(cd "$here/.." && pwd)
top=$root out= dl=
up=$root
while [ "$up" != / ]; do
    if [ -d "$up/.repo" ]; then top=$up; out=$up/out; break; fi
    if [ -e "$up/woa-rockchip/.git" ]; then out=$up/woa-rockchip/out; break; fi
    up=$(dirname "$up")
done
out=${out:-$root/out}
dl=$out/downloads
out=$out/$board
work=$out/work

need_tools() {   # more tools than the common ones
    local t missing=()
    for t in python3 curl xz 7z wimlib-imagex mformat mcopy mtype minfo sfdisk sgdisk mkntfs ntfscp ntfscat fsck.fat sha256sum "$@"; do
        command -v "$t" >/dev/null || missing+=("$t")
    done
    [ ${#missing[@]} -eq 0 ] || die "missing tools: ${missing[*]}
On Debian or Ubuntu: sudo apt install python3 curl xz-utils p7zip-full wimtools mtools fdisk gdisk ntfs-3g dosfstools"
    python3 -c 'import sys; sys.exit(sys.version_info < (3, 11))' || die "python 3.11 or newer is needed"
}

space_note() {   # only a note: Btrfs and XFS share the copied blocks, and a kept work folder is already there
    local free
    free=$(df --output=avail -BG "$out" | tail -1 | tr -dc 0-9)
    [ "$free" -ge 60 ] || echo "Note: $free GB free in $out; a build needs about 60 GB on ext4 and stops without them." >&2
}

find_windows() {   # what is needed, in words -> the one Windows file in the board's iso/ (or in iso/ of the workspace)
    local dir found=()
    for dir in "$here/iso" "$top/iso"; do
        mapfile -t found < <(find "$dir" -maxdepth 1 \( -iname '*.iso' -o -iname '*.esd' -o -iname '*.wim' \) 2>/dev/null | sort)
        [ ${#found[@]} -eq 0 ] || break
    done
    [ ${#found[@]} -eq 1 ] || die "put exactly one $1 .iso, .esd or .wim in $here/iso (found ${#found[@]}; see iso/README.md there), or name it with --windows"
    echo "${found[0]}"
}

# config/assets.conf: <name> <sha256> <url>, one per line. Each file is downloaded once and checked every time.
# IMAGE_ASSETS=<folder> has local copies, by the file name at the end of each address.
fetch() {   # name -> path of the checked file
    local name=$1 line sha url f=$dl/$1
    line=$(awk -v n="$name" '$1 == n {print $2, $3}' "$here/config/assets.conf")
    [ -n "$line" ] || die "config/assets.conf has no entry $name"
    read -r sha url <<<"$line"
    if [ ! -f "$f" ] || ! echo "$sha  $f" | sha256sum -c --quiet >/dev/null 2>&1; then
        mkdir -p "$(dirname "$f")"
        rm -f "$f.part"
        local try local_copy=${IMAGE_ASSETS:+$IMAGE_ASSETS/${url##*/}}
        if [ -n "$local_copy" ] && [ -f "$local_copy" ]; then
            echo "  $name from $IMAGE_ASSETS" >&2
            cp "$local_copy" "$f.part"
        else
            echo "  downloading $name" >&2
            # Resume, do not restart: Microsoft's server ends the runtime downloads after about 2 MB every time.
            for try in $(seq 1 60); do
                curl -fsSL --connect-timeout 30 --speed-limit 1000 --speed-time 60 --retry 3 -C - -o "$f.part" "$url" >&2 && break
                [ "$try" -lt 60 ] || die "$name: download failed ($url)"
                echo "  $name: cut off at $(stat -c%s "$f.part" 2>/dev/null || echo 0) bytes, resuming" >&2
            done
        fi
        echo "$sha  $f.part" | sha256sum -c --quiet >&2 || die "$name: checksum mismatch ($url)"
        mv "$f.part" "$f"
    fi
    echo "$f"
}

# A source project of default.xml: the one repo sync brought, else only this one, fetched to out/src at the revision
# default.xml names. Its submodules are the caller's to fetch.
source_tree() {   # path in default.xml -> folder
    local dir=$top/$1 name rev
    if [ ! -e "$dir/.git" ]; then
        dir=$(dirname "$dl")/src/$1
        read -r name rev < <(python3 - "$root/default.xml" "$1" <<'PY'
import sys, xml.etree.ElementTree as ET
p = next(p for p in ET.parse(sys.argv[1]).getroot().iter('project') if p.get('path') == sys.argv[2])
print(p.get('name'), p.get('revision'))
PY
        ) || die "default.xml has no project $1"
        echo "  fetching $name ($rev)" >&2
        [ -e "$dir/.git" ] || git init -q "$dir"
        git -C "$dir" fetch -q --depth=1 "https://github.com/$name" "$rev" >&2 || die "$name: no revision $rev"
        git -C "$dir" checkout -q --detach FETCH_HEAD >&2 || die "$dir: could not switch to $rev"
    fi
    echo "$dir"
}
