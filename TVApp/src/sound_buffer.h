// Stereo samples between the network and the speakers. One thread writes and one reads.
#pragma once
#include <stdatomic.h>
#include <stddef.h>
#include <stdint.h>

enum {
    SOUND_RATE = 48000,
    SOUND_CAPACITY = 16384,                  // frames, a power of two
    SOUND_START = SOUND_RATE * 30 / 1000,    // waits for this much, one game frame and some jitter
    SOUND_MOST = SOUND_RATE * 70 / 1000,     // more than this only adds delay
};

typedef struct {
    int16_t samples[SOUND_CAPACITY * 2];
    atomic_uint written, read;
    int is_playing; // reader only
} sound_buffer;

void sound_buffer_write(sound_buffer *b, const uint8_t *little_endian, size_t frames);
void sound_buffer_read(sound_buffer *b, int16_t *out, size_t frames);
unsigned sound_buffer_waiting(sound_buffer *b);
