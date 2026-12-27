// A tiny deterministic core for the player tests. Each frame is a 4x2
// picture (with padded rows) whose first pixel is player one's buttons, and
// eight stereo samples. Save memory byte 0 counts the frames run.
//
// A game starting with "BAD" is refused; one starting with "END" asks to
// quit on its first frame. With a device in the second port, the second row
// shows it and its light gun: device, x, y, button bits. The state is the
// save memory; a reset clears it.
#include "libretro.h"

#include <string.h>

#define EXPORT __attribute__((visibility("default")))
#define WIDTH 4
#define HEIGHT 2
#define PITCH_PIXELS 6

static retro_environment_t environment;
static retro_video_refresh_t video;
static retro_audio_sample_t audio;
static retro_audio_sample_batch_t audio_batch;
static retro_input_poll_t input_poll;
static retro_input_state_t input_state;
static unsigned char save_memory[16];
static bool ends_at_once;
static bool option_ok;
static unsigned gun_port_device;

EXPORT void retro_set_environment(retro_environment_t callback) {
    environment = callback;
    static const struct retro_variable options[] = {
        {"fake_speed", "Speed; normal|fast"},
        {NULL, NULL},
    };
    environment(RETRO_ENVIRONMENT_SET_VARIABLES, (void *)options);
}
EXPORT void retro_set_video_refresh(retro_video_refresh_t callback) { video = callback; }
EXPORT void retro_set_audio_sample(retro_audio_sample_t callback) { audio = callback; }
EXPORT void retro_set_audio_sample_batch(retro_audio_sample_batch_t callback) { audio_batch = callback; }
EXPORT void retro_set_input_poll(retro_input_poll_t callback) { input_poll = callback; }
EXPORT void retro_set_input_state(retro_input_state_t callback) { input_state = callback; }
EXPORT void retro_init(void) {
    memset(save_memory, 0, sizeof(save_memory));
    gun_port_device = 0;
}
EXPORT void retro_deinit(void) {}
EXPORT unsigned retro_api_version(void) { return RETRO_API_VERSION; }

EXPORT void retro_get_system_info(struct retro_system_info *info) {
    memset(info, 0, sizeof(*info));
    info->library_name = "Fake";
    info->library_version = "1";
    info->valid_extensions = "fake";
}

EXPORT void retro_get_system_av_info(struct retro_system_av_info *info) {
    memset(info, 0, sizeof(*info));
    info->geometry.base_width = info->geometry.max_width = WIDTH;
    info->geometry.base_height = info->geometry.max_height = HEIGHT;
    info->timing.fps = 50;
    info->timing.sample_rate = 400;
}

EXPORT bool retro_load_game(const struct retro_game_info *game) {
    if (game == NULL || game->size < 3 || memcmp(game->data, "BAD", 3) == 0) return false;
    ends_at_once = memcmp(game->data, "END", 3) == 0;
    enum retro_pixel_format format = RETRO_PIXEL_FORMAT_XRGB8888;
    struct retro_variable option = {"fake_speed", NULL};
    option_ok = environment(RETRO_ENVIRONMENT_GET_VARIABLE, &option) && strcmp(option.value, "normal") == 0;
    return environment(RETRO_ENVIRONMENT_SET_PIXEL_FORMAT, &format);
}
EXPORT void retro_unload_game(void) {}

EXPORT void retro_run(void) {
    input_poll();
    save_memory[0]++;
    if (ends_at_once) environment(RETRO_ENVIRONMENT_SHUTDOWN, NULL);

    static uint32_t pixels[PITCH_PIXELS * HEIGHT];
    memset(pixels, 0xEE, sizeof(pixels));
    for (int y = 0; y < HEIGHT; y++) {
        for (int x = 0; x < WIDTH; x++) pixels[y * PITCH_PIXELS + x] = y * 16 + x;
    }
    pixels[0] = (uint16_t)input_state(0, RETRO_DEVICE_JOYPAD, 0, RETRO_DEVICE_ID_JOYPAD_MASK);
    pixels[1] = option_ok;
    if (gun_port_device != 0) {
        uint32_t *row = pixels + PITCH_PIXELS;
        row[0] = gun_port_device;
        row[1] = (uint16_t)input_state(1, RETRO_DEVICE_LIGHTGUN, 0, RETRO_DEVICE_ID_LIGHTGUN_SCREEN_X);
        row[2] = (uint16_t)input_state(1, RETRO_DEVICE_LIGHTGUN, 0, RETRO_DEVICE_ID_LIGHTGUN_SCREEN_Y);
        row[3] = input_state(1, RETRO_DEVICE_LIGHTGUN, 0, RETRO_DEVICE_ID_LIGHTGUN_TRIGGER)
            | input_state(1, RETRO_DEVICE_LIGHTGUN, 0, RETRO_DEVICE_ID_LIGHTGUN_IS_OFFSCREEN) << 1
            | input_state(2, RETRO_DEVICE_LIGHTGUN, 0, RETRO_DEVICE_ID_LIGHTGUN_START) << 2;
    }
    video(pixels, WIDTH, HEIGHT, PITCH_PIXELS * sizeof(uint32_t));

    int16_t samples[14];
    for (int i = 0; i < 14; i++) samples[i] = i;
    audio_batch(samples, 7);
    audio(100, -100);
}

EXPORT void *retro_get_memory_data(unsigned id) { return id == RETRO_MEMORY_SAVE_RAM ? save_memory : NULL; }
EXPORT size_t retro_get_memory_size(unsigned id) { return id == RETRO_MEMORY_SAVE_RAM ? sizeof(save_memory) : 0; }
EXPORT void retro_set_controller_port_device(unsigned port, unsigned device) { if (port == 1) gun_port_device = device; }
EXPORT void retro_reset(void) { memset(save_memory, 0, sizeof(save_memory)); }
EXPORT size_t retro_serialize_size(void) { return sizeof(save_memory); }
EXPORT bool retro_serialize(void *data, size_t size) {
    if (size < sizeof(save_memory)) return false;
    memcpy(data, save_memory, sizeof(save_memory));
    return true;
}
EXPORT bool retro_unserialize(const void *data, size_t size) {
    if (size != sizeof(save_memory)) return false;
    memcpy(save_memory, data, size);
    return true;
}
