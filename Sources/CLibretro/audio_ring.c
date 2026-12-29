#include "audio_ring.h"

#include <stdatomic.h>
#include <stdlib.h>

struct omniemu_audio_ring {
    float *samples;
    size_t capacity;
    // Both only grow; the slot is the value masked by capacity - 1.
    _Atomic size_t written;
    _Atomic size_t read;
};

omniemu_audio_ring *omniemu_audio_ring_create(size_t capacity) {
    size_t rounded = 1;
    while (rounded < capacity) rounded <<= 1;
    omniemu_audio_ring *ring = calloc(1, sizeof(*ring));
    if (ring == NULL) return NULL;
    ring->samples = calloc(rounded * 2, sizeof(float));
    if (ring->samples == NULL) {
        free(ring);
        return NULL;
    }
    ring->capacity = rounded;
    return ring;
}

void omniemu_audio_ring_destroy(omniemu_audio_ring *ring) {
    free(ring->samples);
    free(ring);
}

size_t omniemu_audio_ring_capacity(const omniemu_audio_ring *ring) {
    return ring->capacity;
}

size_t omniemu_audio_ring_count(const omniemu_audio_ring *ring) {
    // `read` first: it can only catch up with a `written` loaded later.
    size_t read = atomic_load_explicit(&ring->read, memory_order_acquire);
    size_t written = atomic_load_explicit(&ring->written, memory_order_acquire);
    return written - read;
}

size_t omniemu_audio_ring_write(omniemu_audio_ring *ring, const float *interleaved, size_t frames) {
    size_t written = atomic_load_explicit(&ring->written, memory_order_relaxed);
    size_t read = atomic_load_explicit(&ring->read, memory_order_acquire);
    size_t space = ring->capacity - (written - read);
    size_t count = frames < space ? frames : space;
    for (size_t i = 0; i < count; i++) {
        size_t slot = ((written + i) & (ring->capacity - 1)) * 2;
        ring->samples[slot] = interleaved[i * 2];
        ring->samples[slot + 1] = interleaved[i * 2 + 1];
    }
    atomic_store_explicit(&ring->written, written + count, memory_order_release);
    return count;
}

size_t omniemu_audio_ring_read(omniemu_audio_ring *ring, float *left, float *right, size_t frames) {
    size_t read = atomic_load_explicit(&ring->read, memory_order_relaxed);
    size_t written = atomic_load_explicit(&ring->written, memory_order_acquire);
    size_t available = written - read;
    size_t count = frames < available ? frames : available;
    for (size_t i = 0; i < count; i++) {
        size_t slot = ((read + i) & (ring->capacity - 1)) * 2;
        left[i] = ring->samples[slot];
        right[i] = ring->samples[slot + 1];
    }
    for (size_t i = count; i < frames; i++) {
        left[i] = 0;
        right[i] = 0;
    }
    atomic_store_explicit(&ring->read, read + count, memory_order_release);
    return count;
}
