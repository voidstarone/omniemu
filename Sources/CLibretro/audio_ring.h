#ifndef OMNIEMU_AUDIO_RING_H
#define OMNIEMU_AUDIO_RING_H

#include <stddef.h>

/// Lock-free ring of interleaved stereo float frames for one writer thread
/// and one reader thread. It lives in C because the reader is the realtime
/// audio thread, and Swift's atomics need macOS 15.
typedef struct omniemu_audio_ring omniemu_audio_ring;

/// `capacity` is in frames and is rounded up to a power of two.
omniemu_audio_ring *_Nullable omniemu_audio_ring_create(size_t capacity);
void omniemu_audio_ring_destroy(omniemu_audio_ring *_Nonnull ring);
size_t omniemu_audio_ring_capacity(const omniemu_audio_ring *_Nonnull ring);
/// Frames waiting to be read.
size_t omniemu_audio_ring_count(const omniemu_audio_ring *_Nonnull ring);
/// Returns the frames stored; those that do not fit are dropped.
size_t omniemu_audio_ring_write(omniemu_audio_ring *_Nonnull ring, const float *_Nonnull interleaved, size_t frames);
/// Fills both channels, padding with silence. Returns the frames read.
size_t omniemu_audio_ring_read(omniemu_audio_ring *_Nonnull ring, float *_Nonnull left, float *_Nonnull right, size_t frames);

#endif
