#include "speaker.h"
#include <stdio.h>
#include "sdl.h"

static SDL_AudioDeviceID device;

static void SDLCALL fill(void *sound, Uint8 *out, int bytes) { sound_buffer_read(sound, (int16_t *)out, (size_t)bytes / 4); }

int speaker_open(sound_buffer *sound) {
    if (sdl.Init(SDL_INIT_AUDIO) != 0) { fprintf(stderr, "sound: %s\n", sdl.GetError()); return -1; }
    SDL_AudioSpec want = {.freq = SOUND_RATE, .format = AUDIO_S16LSB, .channels = 2, .samples = 256,
                          .callback = fill, .userdata = sound}, got = {0};
    device = sdl.OpenAudioDevice(NULL, 0, &want, &got, 0);
    if (!device) { fprintf(stderr, "sound: %s\n", sdl.GetError()); return -1; }
    fprintf(stderr, "sound through %s, %d samples at a time\n", sdl.GetCurrentAudioDriver(), got.samples);
    sdl.PauseAudioDevice(device, 0);
    return 0;
}
void speaker_close(void) { if (device) sdl.CloseAudioDevice(device); device = 0; }
