#include "clip.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { HEADER_WORDS = 6, MAX_FRAMES = 100000 };

static const uint32_t FLASH_BIT = 0x80000000u; // set in a frame's length

static uint32_t word(const uint8_t *p) { // little endian
    return p[0] | p[1] << 8 | p[2] << 16 | (uint32_t)p[3] << 24;
}

static uint8_t *read_all(const char *path, size_t *size) {
    FILE *f = fopen(path, "rb");
    if (!f) return NULL;
    uint8_t *data = NULL;
    if (fseek(f, 0, SEEK_END) == 0) {
        long length = ftell(f);
        rewind(f);
        if (length > 0 && (data = malloc((size_t)length))) {
            *size = fread(data, 1, (size_t)length, f);
            if (*size != (size_t)length) { free(data); data = NULL; }
        }
    }
    fclose(f);
    return data;
}

int clip_load(const char *path, clip *out) {
    memset(out, 0, sizeof *out);
    size_t size = 0;
    uint8_t *d = read_all(path, &size);
    if (!d) return -1;
    out->storage = d;
    if (size < HEADER_WORDS * 4 || memcmp(d, "TVP1", 4) != 0) goto bad;
    out->width = word(d + 4);
    out->height = word(d + 8);
    out->fps = word(d + 12);
    out->codec = (clip_codec)word(d + 16);
    out->count = word(d + 20);
    if (!out->fps || !out->count || out->count > MAX_FRAMES) goto bad;

    out->frames = calloc(out->count, sizeof *out->frames);
    if (!out->frames) goto bad;
    size_t at = HEADER_WORDS * 4;
    for (uint32_t i = 0; i < out->count; i++) {
        if (size - at < 4) goto bad;
        uint32_t header = word(d + at), length = header & ~FLASH_BIT;
        at += 4;
        if (length > size - at) goto bad;
        out->frames[i] = (clip_frame){d + at, length, (header & FLASH_BIT) != 0};
        at += length;
    }
    return 0;
bad:
    clip_free(out);
    return -1;
}

void clip_free(clip *c) {
    free(c->frames);
    free(c->storage);
    memset(c, 0, sizeof *c);
}
