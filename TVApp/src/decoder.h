// What the app needs from a video decoder. Each decode path is one implementation.
#pragma once
#include "video_format.h"

typedef struct decoder {
    const char *name;
    int (*open)(const video_format *format);                          // 0 on success
    int (*submit)(const uint8_t *data, uint32_t size, int64_t pts);   // 0 on success
    int (*queued)(void);                                              // frames waiting, -1 if unknown
    void (*close)(void);
    void (*shutdown)(void);
    const char *(*error)(void);
} decoder;

// NULL if the TV's library cannot be loaded.
const decoder *ndl_decoder(const char *app_id);
