#ifndef MAMER_AUDIO_RING_H
#define MAMER_AUDIO_RING_H

#include <stddef.h>

/// Lock-free ring of interleaved stereo float frames for one writer thread
/// and one reader thread. It lives in C because the reader is the realtime
/// audio thread, and Swift's atomics need macOS 15.
typedef struct mamer_audio_ring mamer_audio_ring;

/// `capacity` is in frames and is rounded up to a power of two.
mamer_audio_ring *_Nullable mamer_audio_ring_create(size_t capacity);
void mamer_audio_ring_destroy(mamer_audio_ring *_Nonnull ring);
size_t mamer_audio_ring_capacity(const mamer_audio_ring *_Nonnull ring);
/// Frames waiting to be read.
size_t mamer_audio_ring_count(const mamer_audio_ring *_Nonnull ring);
/// Returns the frames stored; those that do not fit are dropped.
size_t mamer_audio_ring_write(mamer_audio_ring *_Nonnull ring, const float *_Nonnull interleaved, size_t frames);
/// Fills both channels, padding with silence. Returns the frames read.
size_t mamer_audio_ring_read(mamer_audio_ring *_Nonnull ring, float *_Nonnull left, float *_Nonnull right, size_t frames);

#endif
