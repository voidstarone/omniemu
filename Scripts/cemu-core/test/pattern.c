// SPDX-FileCopyrightText: Copyright 2026 OmniEmu
// SPDX-License-Identifier: MPL-2.0

// A Wii U program of our own that shows what reaches it, for frontend.cpp to
// read back: a row of 32 squares per number, bright for a one. It also plays
// 500 Hz on the TV and 1000 Hz on the GamePad, rumbles while X is held, and
// ends itself with + and - together.

typedef unsigned int u32;
typedef unsigned short u16;
typedef short s16;
typedef unsigned char u8;

enum { TV, GAMEPAD };
enum { ButtonX = 0x2000, ButtonPlus = 0x0008, ButtonMinus = 0x0004 };
enum { FrameTicks = 62156250 / 60 };

u32 OSDynLoad_Acquire(const char* name, u32* library);
u32 OSDynLoad_FindExport(u32 library, u32 is_data, const char* name, void* address);

/// The compiler calls it by itself.
void* memset(void* memory, int value, unsigned long size) {
    for (volatile u8* byte = memory; size > 0; --size) {
        *byte++ = (u8)value;
    }
    return memory;
}

static void* Find(const char* library_name, const char* name) {
    u32 library = 0;
    void* address = 0;
    OSDynLoad_Acquire(library_name, &library);
    OSDynLoad_FindExport(library, 0, name, &address);
    return address;
}

static void (*SetBuffer)(u32 screen, u32 buffer);
static void (*Enable)(u32 screen, u32 enable);
static void (*Clear)(u32 screen, u32 color);
static void (*PutPixel)(u32 screen, int x, int y, u32 color);
static void (*Flip)(u32 screen);

typedef struct {
    u32 hold, trigger, release;
    u32 left_stick[2], right_stick[2];
    u8 motion[0x52 - 0x1C];
    u16 touch_x, touch_y, is_touched, touch_error;
    u8 rest[0xAC - 0x5A];
} __attribute__((aligned(8))) GamePadState;

typedef struct {
    u16 format, loops;
    u32 loop_offset, end_offset, current_offset;
    const s16* samples;
} Offsets;

typedef struct {
    u16 volume;
    s16 delta;
} Volume;

typedef struct {
    u16 ratio_high, ratio_low, fraction, history[4];
} Resampling;

static s16 waves[2][64] __attribute__((aligned(64)));

/// A square wave of `period` samples at 32000 a second.
static void Play(u32 device, u32 period) {
    void* (*acquire)(u32, u32, u32) = Find("sndcore2", "AXAcquireVoice");
    void (*set_type)(void*, u32) = Find("sndcore2", "AXSetVoiceType");
    void (*set_volume)(void*, const Volume*) = Find("sndcore2", "AXSetVoiceVe");
    int (*set_mix)(void*, u32, u32, const Volume*) = Find("sndcore2", "AXSetVoiceDeviceMix");
    void (*set_offsets)(void*, const Offsets*) = Find("sndcore2", "AXSetVoiceOffsets");
    void (*set_resampling)(void*, const Resampling*) = Find("sndcore2", "AXSetVoiceSrc");
    void (*set_state)(void*, u32) = Find("sndcore2", "AXSetVoiceState");
    static Volume mix[2][24];
    static Offsets offsets[2];
    static Volume full = {0x8000, 0};
    static Resampling none = {1, 0, 0, {0, 0, 0, 0}};

    for (u32 i = 0; i < period; ++i) {
        waves[device][i] = i < period / 2 ? 8000 : -8000;
    }
    mix[device][0].volume = 0x8000;
    mix[device][1].volume = 0x8000;
    offsets[device].format = 0xA; // PCM16
    offsets[device].loops = 1;
    offsets[device].loop_offset = 0;
    offsets[device].end_offset = period - 1;
    offsets[device].current_offset = 0;
    offsets[device].samples = waves[device];

    void* voice = acquire(31, 0, 0);
    set_type(voice, 0);
    set_volume(voice, &full);
    set_mix(voice, device, 0, mix[device]);
    set_offsets(voice, &offsets[device]);
    set_resampling(voice, &none);
    set_state(voice, 1);
}

static void Show(u32 screen, u32 width, u32 row, u32 number) {
    const u32 side = width / 32;
    for (u32 bit = 0; bit < 32; ++bit) {
        const u32 color = number >> (31 - bit) & 1 ? 0xFFFFFF00 : 0x20202000;
        for (u32 y = 2; y < side - 2; ++y) {
            for (u32 x = 2; x < side - 2; ++x) {
                PutPixel(screen, bit * side + x, row * side + y, color);
            }
        }
    }
}

void _start(void) {
    void (*initialize)(void) = Find("coreinit", "OSScreenInit");
    SetBuffer = Find("coreinit", "OSScreenSetBufferEx");
    Enable = Find("coreinit", "OSScreenEnableEx");
    Clear = Find("coreinit", "OSScreenClearBufferEx");
    PutPixel = Find("coreinit", "OSScreenPutPixelEx");
    Flip = Find("coreinit", "OSScreenFlipBuffersEx");
    void (*sleep)(long long ticks) = Find("coreinit", "OSSleepTicks");
    long long (*time)(void) = Find("coreinit", "OSGetTime");
    void (*leave)(int status) = Find("coreinit", "exit");
    int (*read)(int, GamePadState*, u32, int*) = Find("vpad", "VPADRead");
    int (*rumble)(int, const u8*, u32) = Find("vpad", "VPADControlMotor");
    int (*probe)(int, u32*) = Find("padscore", "WPADProbe");
    void (*start_sound)(void) = Find("sndcore2", "AXInit");

    initialize();
    SetBuffer(TV, 0xF4000000);
    SetBuffer(GAMEPAD, 0xF4000000 + 1280 * 720 * 4 * 2);
    Enable(TV, 1);
    Enable(GAMEPAD, 1);
    start_sound();
    Play(TV, 64);
    Play(GAMEPAD, 32);
    static u8 pattern[15];
    for (u32 i = 0; i < sizeof(pattern); ++i) {
        pattern[i] = 0xFF;
    }

    static GamePadState state;
    const long long start = time();
    for (u32 frame = 0;; ++frame) {
        int error = 0;
        read(0, &state, 1, &error);
        u32 pads = 0;
        for (u32 channel = 0; channel < 4; ++channel) {
            u32 type = 0;
            pads |= (probe(channel, &type) == 0) << channel;
        }
        if (state.hold & ButtonX) {
            rumble(0, pattern, 120);
        } else {
            rumble(0, pattern, 0);
        }
        if ((state.hold & ButtonPlus) && (state.hold & ButtonMinus)) {
            leave(0);
        }
        const u32 numbers[] = {
            0xA5A5F00F,
            frame,
            state.hold,
            (u32)state.is_touched << 31 | (u32)state.touch_x << 12 | state.touch_y,
            state.left_stick[0], state.left_stick[1], state.right_stick[0], state.right_stick[1],
            pads,
            (u32)(time() - start) / 62156, // milliseconds, for the first 69 seconds
        };
        for (u32 screen = TV; screen <= GAMEPAD; ++screen) {
            Clear(screen, screen == TV ? 0x00308000 : 0x80300000);
            for (u32 row = 0; row < sizeof(numbers) / sizeof(numbers[0]); ++row) {
                Show(screen, screen == TV ? 1280 : 854, row, numbers[row]);
            }
            Flip(screen);
        }
        sleep(FrameTicks);
    }
}
