/* SPDX-License-Identifier: BSD-2-Clause-Patent
 * Copyright (c) 2026, Notime2d8
 * Runs gpt_renew() on an image file (Linux). build.sh does not need it. */
#include <stdio.h>
#include <sys/types.h>
#include "gpt.h"
static int rd(void *c, u64 l, void *b, u32 n) { return fseeko(c, (off_t)(l * SEC), 0) || fread(b, SEC, n, c) != n; }
static int wr(void *c, u64 l, const void *b, u32 n) { return fseeko(c, (off_t)(l * SEC), 0) || fwrite(b, SEC, n, c) != n; }
static int rn(void *c, void *b, u32 n) { (void)c; FILE *f = fopen("/dev/urandom", "rb"); int r = fread(b, 1, n, f) != n; fclose(f); return r; }
static u8 m[SEC], h[SEC], e[GPT_ENTRIES];
int main(int argc, char **argv)
{
    if (argc != 3) return 1;
    FILE *f = fopen(argv[1], "r+b");
    if (!f) return 1;
    fseeko(f, 0, SEEK_END);
    gpt_disk d = { f, rd, wr, rn, (u64)ftello(f) / SEC };
    int renewed = 0, rc = gpt_renew(&d, m, h, e, argv[2], &renewed);
    printf("step %d, renewed %d\n", rc, renewed);
    return fclose(f) || rc;
}
