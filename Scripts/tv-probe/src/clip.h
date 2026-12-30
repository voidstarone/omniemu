// A looping test clip. Only its first frame is a key frame, so every flash starts on an
// ordinary frame and decodes as fast as normal game video.
#pragma once
#include <stddef.h>
#include <stdint.h>

typedef enum { CLIP_H264 = 1, CLIP_HEVC = 2 } clip_codec;

typedef struct { const uint8_t *data; uint32_t size; int flash; } clip_frame;

typedef struct {
    uint32_t width, height, fps;
    clip_codec codec;
    uint32_t count;
    clip_frame *frames;
    uint8_t *storage;
} clip;

int clip_load(const char *path, clip *out); // 0 on success
void clip_free(clip *c);
