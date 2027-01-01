/* SPDX-License-Identifier: BSD-2-Clause-Patent
 * Copyright (c) 2026, Notime2d8
 *
 * novagpt.exe <disk number> <image GUID>: gives a Nova or Vita card or eMMC
 * its own GUIDs (gpt.h).
 * Runs in WinPE from deploy-nova.cmd or deploy-vita-sd.cmd, which restarts afterwards so that
 * nothing keeps the old table. Exit code 0: new GUIDs; 10: it had its own
 * already; 100 + step: failed.
 */
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <winioctl.h>
#include <stdio.h>
#include <stdlib.h>

#include "gpt.h"

BOOLEAN NTAPI SystemFunction036(PVOID, ULONG); /* RtlGenRandom, advapi32 */

static _Alignas(4096) unsigned char bounce[32 * SEC];
static unsigned char mbr[SEC], head[SEC], entries[GPT_ENTRIES];

static int seek(HANDLE h, u64 lba)
{
    LARGE_INTEGER at;
    at.QuadPart = (LONGLONG)(lba * SEC);
    return !SetFilePointerEx(h, at, NULL, FILE_BEGIN);
}
static int disk_read(void *c, u64 lba, void *buf, u32 n)
{
    DWORD got;
    if (seek(c, lba) || !ReadFile(c, bounce, n * SEC, &got, NULL) || got != n * SEC) return 1;
    memcpy(buf, bounce, got);
    return 0;
}
static int disk_write(void *c, u64 lba, const void *buf, u32 n)
{
    DWORD put;
    memcpy(bounce, buf, n * SEC);
    return seek(c, lba) || !WriteFile(c, bounce, n * SEC, &put, NULL) || put != n * SEC;
}
static int rnd(void *c, void *buf, u32 n) { (void)c; return !SystemFunction036(buf, n); }

int main(int argc, char **argv)
{
    char path[64];
    DISK_GEOMETRY_EX geo;
    DWORD got;
    gpt_disk d;
    int rc, renewed = 0;

    if (argc != 3 || argv[1][0] < '0' || argv[1][0] > '9') {
        puts("usage: novagpt <disk number> <disk GUID of the image>");
        return 1;
    }
    snprintf(path, sizeof path, "\\\\.\\PhysicalDrive%d", atoi(argv[1]));
    HANDLE h = CreateFileA(path, GENERIC_READ | GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE, NULL,
                           OPEN_EXISTING, FILE_FLAG_NO_BUFFERING | FILE_FLAG_WRITE_THROUGH, NULL);
    if (h == INVALID_HANDLE_VALUE) {
        printf("cannot open %s (error %lu)\n", path, GetLastError());
        return 2;
    }
    if (!DeviceIoControl(h, IOCTL_DISK_GET_DRIVE_GEOMETRY_EX, NULL, 0, &geo, sizeof geo, &got, NULL) ||
        geo.Geometry.BytesPerSector != SEC) {
        printf("%s: no 512-byte sectors (error %lu)\n", path, GetLastError());
        return 3;
    }
    d.ctx = h;
    d.read = disk_read;
    d.write = disk_write;
    d.random = rnd;
    d.sectors = (u64)geo.DiskSize.QuadPart / SEC;
    rc = gpt_renew(&d, mbr, head, entries, argv[2], &renewed);
    FlushFileBuffers(h);
    CloseHandle(h);
    if (rc) {
        printf("%s: stopped at step %d (error %lu); %s\n", path, rc, GetLastError(),
               rc < 20 ? "nothing was written" : "the table may be half written");
        return 100 + rc;
    }
    printf("%s: %s\n", path, renewed ? "new disk and partition GUIDs written" : "has its own GUIDs already");
    return renewed ? 0 : 10;
}
