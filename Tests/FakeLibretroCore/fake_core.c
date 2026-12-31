// A tiny deterministic core for the player tests. Each frame is a 4x2
// picture (with padded rows) whose first pixel is player one's buttons, and
// eight stereo samples. Save memory byte 0 counts the frames run.
//
// A game starting with "BAD" is refused; one starting with "END" asks to
// quit on its first frame. With a device in the second port, the second row
// shows it and its light gun: device, x, y, button bits. The state is the
// save memory; a reset clears it. One starting with "KEY" shows a computer's
// input in the second row: the key told last with the modifiers above it, how
// many keys are down, whether that key is, and the mouse's x with its left
// button above it. One starting with "DIS" is on a disc: save memory byte 1
// tells whether the drive is open and byte 2 the first letter of the disc's
// file; one named "x" cannot be read. One starting with "MIC" shows in the
// second row what the microphone gives: its rate, how many samples, and the
// first two of them. One starting with "CAM" shows there the size, the bytes
// per row and the last pixel of what the camera saw. One starting with "RUM"
// shakes: on its first frame the first pad strongly for a moment only and the
// second one weakly for good.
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
static bool pulls_wheel;
static struct retro_rumble_interface motors;
static bool option_ok;
static unsigned gun_port_device;
static bool has_keyboard;
static unsigned last_key, keys_down;

static void key_event(bool down, unsigned key, uint32_t character, uint16_t modifiers) {
    (void)character;
    last_key = key | (unsigned)modifiers << 16;
    keys_down += down ? 1 : -1;
}

static struct retro_microphone_interface microphones;
static retro_microphone_t *microphone;

static bool open_microphone(void) {
    microphones.interface_version = RETRO_MICROPHONE_INTERFACE_VERSION;
    if (!environment(RETRO_ENVIRONMENT_GET_MICROPHONE_INTERFACE, &microphones)) return false;
    microphone = microphones.open_mic(NULL);
    int16_t sample;
    // Off until it is switched on.
    return microphone && microphones.read_mic(microphone, &sample, 1) == -1 && microphones.set_mic_state(microphone, true)
        && microphones.get_mic_state(microphone);
}

static struct retro_camera_callback camera;
static bool looks;
static uint32_t seen[4];

static void see(const uint32_t *picture, unsigned width, unsigned height, size_t pitch) {
    seen[0] = width;
    seen[1] = height;
    seen[2] = (uint32_t)pitch;
    seen[3] = picture[height * pitch / sizeof *picture - 1];
}

static bool find_camera(void) {
    camera = (struct retro_camera_callback){.caps = 1 << RETRO_CAMERA_BUFFER_RAW_FRAMEBUFFER, .frame_raw_framebuffer = see};
    return environment(RETRO_ENVIRONMENT_GET_CAMERA_INTERFACE, &camera);
}

static char inserted;

static bool set_eject_state(bool ejected) {
    save_memory[1] = ejected;
    if (!ejected) save_memory[2] = inserted;
    return true;
}
static bool get_eject_state(void) { return save_memory[1]; }
static unsigned get_image_index(void) { return 0; }
static bool set_image_index(unsigned index) { return index == 0; }
static unsigned get_num_images(void) { return 1; }

static bool replace_image_index(unsigned index, const struct retro_game_info *disc) {
    const char *name = strrchr(disc->path, '/');
    if (index != 0 || !save_memory[1] || !name || name[1] == 'x') return false;
    inserted = name[1];
    return true;
}

static void read_option(void) {
    struct retro_variable option = {"fake_speed", NULL};
    option_ok = environment(RETRO_ENVIRONMENT_GET_VARIABLE, &option) && strcmp(option.value, "normal") == 0;
}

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
    pulls_wheel = memcmp(game->data, "WHE", 3) == 0;
    motors.set_rumble_state = NULL;
    if (memcmp(game->data, "RUM", 3) == 0 && !environment(RETRO_ENVIRONMENT_GET_RUMBLE_INTERFACE, &motors)) return false;
    has_keyboard = memcmp(game->data, "KEY", 3) == 0;
    last_key = keys_down = 0;
    struct retro_keyboard_callback keyboard = {key_event};
    if (has_keyboard && !environment(RETRO_ENVIRONMENT_SET_KEYBOARD_CALLBACK, &keyboard)) return false;
    struct retro_disk_control_callback drive = {
        set_eject_state, get_eject_state, get_image_index, set_image_index, get_num_images, replace_image_index
    };
    if (memcmp(game->data, "DIS", 3) == 0 && !environment(RETRO_ENVIRONMENT_SET_DISK_CONTROL_INTERFACE, &drive)) return false;
    microphone = NULL;
    if (memcmp(game->data, "MIC", 3) == 0 && !open_microphone()) return false;
    camera.start = NULL;
    looks = false;
    if (memcmp(game->data, "CAM", 3) == 0 && !find_camera()) return false;
    enum retro_pixel_format format = RETRO_PIXEL_FORMAT_XRGB8888;
    read_option();
    return environment(RETRO_ENVIRONMENT_SET_PIXEL_FORMAT, &format);
}
EXPORT void retro_unload_game(void) {
    if (microphone) microphones.close_mic(microphone);
}

EXPORT void retro_run(void) {
    bool has_new_options = false;
    if (environment(RETRO_ENVIRONMENT_GET_VARIABLE_UPDATE, &has_new_options) && has_new_options) read_option();
    input_poll();
    if (motors.set_rumble_state && save_memory[0] == 0) {
        motors.set_rumble_state(0, RETRO_RUMBLE_STRONG, 0xFFFF);
        motors.set_rumble_state(0, RETRO_RUMBLE_STRONG, 0);
        motors.set_rumble_state(1, RETRO_RUMBLE_WEAK, 0xFFFF);
        motors.set_rumble_state(99, RETRO_RUMBLE_WEAK, 0xFFFF);
    }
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
    if (has_keyboard) {
        uint32_t *row = pixels + PITCH_PIXELS;
        row[0] = last_key;
        row[1] = keys_down;
        row[2] = input_state(0, RETRO_DEVICE_KEYBOARD, 0, last_key & 0xFFFF);
        row[3] = (uint16_t)input_state(0, RETRO_DEVICE_MOUSE, 0, RETRO_DEVICE_ID_MOUSE_X)
            | input_state(0, RETRO_DEVICE_MOUSE, 0, RETRO_DEVICE_ID_MOUSE_LEFT) << 16;
    }
    if (microphone) {
        uint32_t *row = pixels + PITCH_PIXELS;
        struct retro_microphone_params parameters = {0};
        int16_t heard[3] = {0};
        microphones.get_params(microphone, &parameters);
        row[0] = parameters.rate;
        row[1] = microphones.read_mic(microphone, heard, 3);
        row[2] = heard[0];
        row[3] = heard[1];
    }
    if (camera.start) {
        if (!looks) looks = camera.start();
        memcpy(pixels + PITCH_PIXELS, seen, sizeof seen);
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
// One starting with "WHE" pulls at its steering wheel.
EXPORT bool retro_omniemu_wheel_forces(float forces[4]) {
    if (!pulls_wheel) return false;
    forces[0] = 0.5f; forces[1] = 0.25f; forces[2] = -1; forces[3] = 2;
    return true;
}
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
