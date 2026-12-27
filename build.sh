#!/usr/bin/env bash
# SPDX-License-Identifier: BSD-2-Clause-Patent
# Copyright (c) 2026, Notime2d8
#
# Build a Windows 11 card image for one board:
#
#   ./build.sh vita [options]    Anbernic RG Vita Pro (RK3576)
#   ./build.sh nova [options]    Indiedroid Nova (RK3588S)
#   ./build.sh odroid-m2 [...]   Hardkernel ODROID-M2 (RK3588S), never started on a board yet
#
# Only that board's files are downloaded. ./build.sh vita --help and
# ./build.sh nova --help list the options.
set -euo pipefail
here=$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)
case "${1:-}" in
    vita|nova) board=$1; shift; exec "$here/$board/build.sh" "$@" ;;
    odroid-m2) board=$1; shift; NOVA_BOARD=$board exec "$here/nova/build.sh" "$@" ;;
    -h|--help) sed -n '5,12p' "$0" | sed 's/^# \{0,1\}//' ;;
    *) sed -n '5,12p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2 ;;
esac
