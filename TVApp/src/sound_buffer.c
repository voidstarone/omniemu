#include "sound_buffer.h"
#include <string.h>

unsigned sound_buffer_waiting(sound_buffer *b) { return atomic_load(&b->written) - atomic_load(&b->read); }

void sound_buffer_write(sound_buffer *b, const uint8_t *d, size_t frames) {
    unsigned at = atomic_load(&b->written);
    if (frames > SOUND_CAPACITY - (at - atomic_load(&b->read))) return;
    for (size_t i = 0; i < frames; i++, at++, d += 4) {
        int16_t *s = &b->samples[(at % SOUND_CAPACITY) * 2];
        s[0] = (int16_t)(d[0] | d[1] << 8);
        s[1] = (int16_t)(d[2] | d[3] << 8);
    }
    atomic_store(&b->written, at);
}

void sound_buffer_read(sound_buffer *b, int16_t *out, size_t frames) {
    unsigned at = atomic_load(&b->read), waiting = atomic_load(&b->written) - at;
    if (!b->is_playing && waiting >= SOUND_START) b->is_playing = 1;
    if (waiting > SOUND_MOST) { at += waiting - SOUND_START; waiting = SOUND_START; }
    if (waiting < frames) b->is_playing = 0; // fill up again first
    if (!b->is_playing) {
        memset(out, 0, frames * 4);
    } else {
        for (size_t i = 0; i < frames; i++, at++) memcpy(out + i * 2, &b->samples[(at % SOUND_CAPACITY) * 2], 4);
    }
    atomic_store(&b->read, at);
}
