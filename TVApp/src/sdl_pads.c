#include "sdl_pads.h"
#include <stdio.h>
#include <string.h>

// The light guns also call themselves joysticks; `guns.h` reads them.
enum { GUN_VENDOR = 0x0483, NINTENDO = 0x057E, TRIGGER_CLICKS = 128,
       SHAKE_MS = 1000, SHAKE_AGAIN_MS = 500 };

typedef struct { SDL_GameControllerButton from; pad_button to; } button_pair;
static const button_pair common[] = {
    {SDL_CONTROLLER_BUTTON_BACK, PAD_SELECT}, {SDL_CONTROLLER_BUTTON_START, PAD_START},
    {SDL_CONTROLLER_BUTTON_DPAD_UP, PAD_DPAD_UP}, {SDL_CONTROLLER_BUTTON_DPAD_DOWN, PAD_DPAD_DOWN},
    {SDL_CONTROLLER_BUTTON_DPAD_LEFT, PAD_DPAD_LEFT}, {SDL_CONTROLLER_BUTTON_DPAD_RIGHT, PAD_DPAD_RIGHT},
    {SDL_CONTROLLER_BUTTON_LEFTSHOULDER, PAD_L}, {SDL_CONTROLLER_BUTTON_RIGHTSHOULDER, PAD_R},
    {SDL_CONTROLLER_BUTTON_LEFTSTICK, PAD_L3}, {SDL_CONTROLLER_BUTTON_RIGHTSTICK, PAD_R3},
};
enum { COMMON = sizeof common / sizeof *common };
// SDL names the four after an Xbox pad's places, but after the letters on Nintendo's.
static const button_pair by_place[] = {{SDL_CONTROLLER_BUTTON_A, PAD_B}, {SDL_CONTROLLER_BUTTON_B, PAD_A}, {SDL_CONTROLLER_BUTTON_X, PAD_Y}, {SDL_CONTROLLER_BUTTON_Y, PAD_X}};
static const button_pair by_letter[] = {{SDL_CONTROLLER_BUTTON_A, PAD_A}, {SDL_CONTROLLER_BUTTON_B, PAD_B}, {SDL_CONTROLLER_BUTTON_X, PAD_X}, {SDL_CONTROLLER_BUTTON_Y, PAD_Y}};

static pad_model model_of(SDL_GameController *c) {
    switch (sdl_pad.GameControllerGetType(c)) {
    case SDL_CONTROLLER_TYPE_PS4: return PAD_DUALSHOCK4;
    case SDL_CONTROLLER_TYPE_PS5: return PAD_DUALSENSE;
    default: return PAD_STANDARD;
    }
}

static uint16_t held(SDL_GameController *c, const button_pair *pairs, int count) {
    uint16_t bits = 0;
    for (int i = 0; i < count; i++) if (sdl_pad.GameControllerGetButton(c, pairs[i].from)) bits |= (uint16_t)(1 << pairs[i].to);
    return bits;
}

static int16_t flipped(Sint16 value) { return value == SDL_MIN_SINT16 ? SDL_MAX_SINT16 : (int16_t)-value; }

static pad_state state_of(SDL_GameController *c) {
    pad_state s;
    memset(&s, 0, sizeof s); // the board compares its bytes
    s.model = model_of(c);
    int has_letters = sdl_pad.GameControllerGetVendor(c) == NINTENDO;
    s.buttons = held(c, common, COMMON) | held(c, has_letters ? by_letter : by_place, 4);
    s.sticks[0] = sdl_pad.GameControllerGetAxis(c, SDL_CONTROLLER_AXIS_LEFTX);
    s.sticks[1] = flipped(sdl_pad.GameControllerGetAxis(c, SDL_CONTROLLER_AXIS_LEFTY));
    s.sticks[2] = sdl_pad.GameControllerGetAxis(c, SDL_CONTROLLER_AXIS_RIGHTX);
    s.sticks[3] = flipped(sdl_pad.GameControllerGetAxis(c, SDL_CONTROLLER_AXIS_RIGHTY));
    for (int i = 0; i < 2; i++) {
        Sint16 pull = sdl_pad.GameControllerGetAxis(c, i ? SDL_CONTROLLER_AXIS_TRIGGERRIGHT : SDL_CONTROLLER_AXIS_TRIGGERLEFT);
        s.triggers[i] = (uint8_t)(pull > 0 ? pull >> 7 : 0);
        if (s.triggers[i] >= TRIGGER_CLICKS) s.buttons |= (uint16_t)(1 << (i ? PAD_R2 : PAD_L2));
    }
    return s;
}

static void put(sdl_pads *p, int i) {
    pad_state s = state_of(p->open[i].controller);
    pad_board_put(p->board, p->open[i].id, &s);
}

static int find(const sdl_pads *p, int id) {
    for (int i = 0; i < PAD_SLOTS; i++) if (p->open[i].controller && p->open[i].id == id) return i;
    return -1;
}

static void add(sdl_pads *p, int index) {
    int place = 0;
    while (place < PAD_SLOTS && p->open[place].controller) place++;
    if (place == PAD_SLOTS || sdl_pad.JoystickGetDeviceVendor(index) == GUN_VENDOR) return;
    SDL_GameController *c = sdl_pad.GameControllerOpen(index);
    if (!c) { fprintf(stderr, "pad: %s\n", sdl.GetError()); return; }
    int id = sdl_pad.JoystickInstanceID(sdl_pad.GameControllerGetJoystick(c));
    if (find(p, id) >= 0) { sdl_pad.GameControllerClose(c); return; } // told twice
    p->open[place].controller = c;
    p->open[place].id = id;
    p->open[place].strength = 0;
    fprintf(stderr, "pad %d: %s\n", place + 1, sdl_pad.GameControllerName(c));
    put(p, place);
}

static void drop(sdl_pads *p, int id) {
    int i = find(p, id);
    if (i < 0) return;
    pad_board_remove(p->board, id);
    sdl_pad.GameControllerClose(p->open[i].controller);
    p->open[i].controller = NULL;
}

static void press(sdl_pads *p, int id, int button) {
    int i = find(p, id), press;
    if (i < 0 || p->pressed.count == PRESSES_MOST) return;
    switch (button) {
    case SDL_CONTROLLER_BUTTON_DPAD_UP: press = PAD_UP; break;
    case SDL_CONTROLLER_BUTTON_DPAD_DOWN: press = PAD_DOWN; break;
    case SDL_CONTROLLER_BUTTON_DPAD_LEFT: press = PAD_LEFT; break;
    case SDL_CONTROLLER_BUTTON_DPAD_RIGHT: press = PAD_RIGHT; break;
    case SDL_CONTROLLER_BUTTON_A: press = PAD_OK; break;
    case SDL_CONTROLLER_BUTTON_B: press = PAD_BACK; break;
    case SDL_CONTROLLER_BUTTON_GUIDE: press = PAD_MENU; break;
    default: return;
    }
    p->pressed.all[p->pressed.count++] = (pad_press)press;
}

void sdl_pads_start(sdl_pads *p, pad_board *board) {
    memset(p, 0, sizeof *p);
    p->board = board;
    sdl.SetHint("SDL_JOYSTICK_HIDAPI_GAMECUBE", "0"); // `gamecube.h` reads those
    if (!sdl_pad_load() || sdl_pad.InitSubSystem(SDL_INIT_GAMECONTROLLER) != 0) fprintf(stderr, "no pads: %s\n", sdl.GetError());
}

void sdl_pads_event(sdl_pads *p, const SDL_Event *e) {
    int i;
    switch (e->type) {
    case SDL_CONTROLLERDEVICEADDED: add(p, e->cdevice.which); break;
    case SDL_CONTROLLERDEVICEREMOVED: drop(p, e->cdevice.which); break;
    case SDL_CONTROLLERBUTTONDOWN:
        press(p, e->cbutton.which, e->cbutton.button);
        // fall through
    case SDL_CONTROLLERBUTTONUP: if ((i = find(p, e->cbutton.which)) >= 0) put(p, i); break;
    case SDL_CONTROLLERAXISMOTION: if ((i = find(p, e->caxis.which)) >= 0) put(p, i); break;
    }
}

pad_presses sdl_pads_take(sdl_pads *p) {
    pad_presses pressed = p->pressed;
    p->pressed.count = 0;
    return pressed;
}

void sdl_pads_shake(sdl_pads *p) {
    for (int i = 0; i < PAD_SLOTS; i++) {
        if (!p->open[i].controller) continue;
        uint8_t strength = pad_board_strength(p->board, p->open[i].id);
        Uint32 now = sdl.GetTicks();
        // SDL ends it by itself, should the app hang.
        if (strength == p->open[i].strength && (!strength || now - p->open[i].shaken_at < SHAKE_AGAIN_MS)) continue;
        p->open[i].strength = strength;
        p->open[i].shaken_at = now;
        Uint16 both = (Uint16)(strength * 257);
        sdl_pad.GameControllerRumble(p->open[i].controller, both, both, strength ? SHAKE_MS : 0);
    }
}
