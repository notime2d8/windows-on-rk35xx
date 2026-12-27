#!/usr/bin/env bash
# SPDX-License-Identifier: BSD-2-Clause-Patent
# Copyright (c) 2026, Notime2d8
# Build novagpt.exe for ARM64 Windows with llvm-mingw (CC=<its aarch64-w64-mingw32-clang>). The built file is kept
# next to this script, so the image builder needs no compiler.
set -euo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
cc=${CC:-aarch64-w64-mingw32-clang}
env -u LD_LIBRARY_PATH "$cc" -Os -s -Wall -Wextra -o "$here/novagpt.exe" "$here/novagpt.c" -ladvapi32
