/* SPDX-License-Identifier: BSD-2-Clause-Patent
 * Copyright (c) 2026, Notime2d8
 *
 * The GPT edit behind novagpt.exe, plain C with no headers so that the same
 * code is tested on Linux against an image file (test_gpt.c).
 *
 * An image (Nova or Vita) written to two disks (microSD and eMMC) gives both the same
 * disk and partition GUIDs; Windows then takes one disk offline and boot
 * entries cannot tell them apart. One partition in common is enough, also the
 * firmware's ("uboot"): Windows on the card then stops with 0x7B. This gives
 * the disk and every partition new GUIDs, and moves the backup table to the
 * real end of the disk so that C: can grow. Sector numbers, types and names stay.
 * A disk whose GUID is not the image's any more keeps the GUIDs it has.
 */
typedef unsigned char u8;
typedef unsigned int u32;
typedef unsigned long long u64;

#define SEC 512u
#define GPT_ENTRIES (128u * 128u)

typedef struct {
    void *ctx;
    int (*read)(void *ctx, u64 lba, void *buf, u32 sectors);        /* 0 = ok */
    int (*write)(void *ctx, u64 lba, const void *buf, u32 sectors); /* 0 = ok */
    int (*random)(void *ctx, void *buf, u32 bytes);                 /* 0 = ok */
    u64 sectors;                                                    /* disk size */
} gpt_disk;

/* 0 ok, else the step that failed; nothing is written before step 20. */
static u32 g32(const u8 *p) { return p[0] | p[1] << 8 | p[2] << 16 | (u32)p[3] << 24; }
static u64 g64(const u8 *p) { return g32(p) | (u64)g32(p + 4) << 32; }
static void p32(u8 *p, u32 v) { p[0] = (u8)v; p[1] = (u8)(v >> 8); p[2] = (u8)(v >> 16); p[3] = (u8)(v >> 24); }
static void p64(u8 *p, u64 v) { p32(p, (u32)v); p32(p + 4, (u32)(v >> 32)); }

static u32 crc(const u8 *p, u32 n)
{
    u32 c = 0xFFFFFFFFu;
    while (n--) {
        c ^= *p++;
        for (int i = 0; i < 8; i++) c = c >> 1 ^ (0xEDB88320u & (0u - (c & 1)));
    }
    return ~c;
}

static int name_is(const u8 *entry, const char *want)
{
    const u8 *n = entry + 56;
    for (;; n += 2, want++) {
        if (n[1] || n[0] != (u8)*want) return 0;
        if (!*want) return 1;
    }
}

static void head_crc(u8 *h) { p32(h + 16, 0); p32(h + 16, crc(h, 92)); }

/* image: the disk GUID the image was built with, as text. *renewed tells whether
 * new GUIDs were given. */
static int guid_is(const u8 *g, const char *text)
{
    static const u8 order[16] = { 3, 2, 1, 0, 5, 4, 7, 6, 8, 9, 10, 11, 12, 13, 14, 15 };
    for (u32 i = 0; i < 16; i++) {
        for (int half = 4; half >= 0; half -= 4) {
            u8 v = (u8)(g[order[i]] >> half & 15), c;
            while (*text == '-') text++;
            c = (u8)*text++;
            if (c >= 'a') c = (u8)(c - 32);
            if (c != (v < 10 ? '0' + v : 'A' + v - 10)) return 0;
        }
    }
    return !*text;
}

static int gpt_renew(const gpt_disk *d, u8 *mbr, u8 *h, u8 *e, const char *image, int *renewed)
{
    static const char *const nova[5] = { "uboot", "NOVA", "Nova EFI", "Microsoft Reserved", "Windows" };
    static const char *const vita[4] = { "WINPE", "Windows EFI", "Microsoft Reserved", "Windows" };
    const char *const *names = nova;
    u32 parts = 5;
    u64 last;
    u8 guid[16];

    if (d->read(d->ctx, 0, mbr, 1) || d->read(d->ctx, 1, h, 1)) return 1;
    if (g64(h) != 0x5452415020494645ull || g32(h + 12) != 92) return 2;      /* "EFI PART" */
    if (g64(h + 24) != 1 || g64(h + 72) != 2 || g32(h + 80) != 128 || g32(h + 84) != 128) return 3;
    {
        u32 want = g32(h + 16), got;
        p32(h + 16, 0);
        got = crc(h, 92);
        p32(h + 16, want);
        if (got != want) return 4;
    }
    if (d->read(d->ctx, 2, e, 32)) return 5;
    if (crc(e, GPT_ENTRIES) != g32(h + 88)) return 6;
    /* Only the layouts nova_image.py and vita_image.py make. */
    if (name_is(e, vita[0])) { names = vita; parts = 4; }
    for (u32 i = 0; i < parts; i++) if (!name_is(e + 128 * i, names[i])) return 7;
    if (names == vita ? g64(e + 32) != 65536 :
        g64(e + 32) != 2048 || g64(e + 40) >= 32768 || g64(e + 128 + 32) != 32768) return 8;
    for (u32 i = parts; i < 128; i++) if (g64(e + 128 * i)) return 9;
    last = d->sectors - 1;
    if (g64(e + 128 * (parts - 1) + 40) > last - 33) return 10;

    *renewed = guid_is(h + 56, image);
    if (!*renewed && g64(h + 32) == last && g64(h + 48) == last - 33) return 0;
    for (u32 i = 0; *renewed && i < parts + 1; i++) {   /* 0: the disk's own GUID */
        if (d->random(d->ctx, guid, 16)) return 11;
        guid[7] = (u8)((guid[7] & 0x0F) | 0x40);
        guid[8] = (u8)((guid[8] & 0x3F) | 0x80);
        for (u32 k = 0; k < 16; k++) (i ? e + 128 * (i - 1) + 16 : h + 56)[k] = guid[k];
    }
    p64(h + 48, last - 33);                     /* last usable sector */
    p32(h + 88, crc(e, GPT_ENTRIES));

    /* Backup first: if it stops half way the main table is still whole. */
    p64(h + 24, last);
    p64(h + 32, 1);
    p64(h + 72, last - 32);
    head_crc(h);
    if (d->write(d->ctx, last - 32, e, 32) || d->write(d->ctx, last, h, 1)) return 20;
    p64(h + 24, 1);
    p64(h + 32, last);
    p64(h + 72, 2);
    head_crc(h);
    if (d->write(d->ctx, 2, e, 32) || d->write(d->ctx, 1, h, 1)) return 21;
    if (mbr[450] == 0xEE) {                     /* the protective MBR's size */
        p32(mbr + 458, last > 0xFFFFFFFFull ? 0xFFFFFFFFu : (u32)last);
        if (d->write(d->ctx, 0, mbr, 1)) return 22;
    }
    return 0;
}
