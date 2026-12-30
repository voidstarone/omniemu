#pragma once
#include <stdint.h>

typedef enum { VIDEO_H264 = 1, VIDEO_HEVC = 2 } video_codec;
typedef struct { uint32_t width, height; video_codec codec; } video_format;
