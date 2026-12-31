#include "gamecube.h"
#include <string.h>

enum { SOCKET_SIZE = 9, STICK_REACH = 100, TRIGGER_REACH = 180, // from the middle to the edge
       SHAKE = 0x11, WEAKEST_SHAKE = 32 };

// By bit, named as the Dolphin core reads them: Z is R, and the triggers click as L2 and R2.
static const uint8_t buttons[] = {PAD_A, PAD_B, PAD_X, PAD_Y, PAD_DPAD_LEFT, PAD_DPAD_RIGHT, PAD_DPAD_DOWN, PAD_DPAD_UP,
                                  PAD_START, PAD_R, PAD_R2, PAD_L2};

static int way(int now, int rest, int reach, int most) {
    int value = (now - rest) * most / reach;
    return value > most ? most : value < -most ? -most : value;
}

int gamecube_read(const uint8_t report[GAMECUBE_REPORT], int socket, gamecube_rest *rest, pad_state *out) {
    const uint8_t *s = report + 1 + socket * SOCKET_SIZE, *axes = s + 3;
    if (!(s[0] & 0x30)) { rest->is_there = 0; return 0; } // neither with a cable nor without
    if (!rest->is_there) { rest->is_there = 1; memcpy(rest->axes, axes, GAMECUBE_AXES); }
    memset(out, 0, sizeof *out); // the board compares its bytes
    out->model = PAD_GAMECUBE;
    int held = s[1] | s[2] << 8;
    for (size_t i = 0; i < sizeof buttons; i++) if (held >> i & 1) out->buttons |= (uint16_t)(1 << buttons[i]);
    for (int i = 0; i < 4; i++) out->sticks[i] = (int16_t)way(axes[i], rest->axes[i], STICK_REACH, INT16_MAX);
    for (int i = 0; i < 2; i++) {
        int pull = way(axes[4 + i], rest->axes[4 + i], TRIGGER_REACH, UINT8_MAX);
        out->triggers[i] = (uint8_t)(pull > 0 ? pull : 0);
    }
    return 1;
}

int gamecube_shake(const uint8_t strengths[GAMECUBE_SOCKETS], uint8_t out[GAMECUBE_SHAKE]) {
    uint8_t now[GAMECUBE_SHAKE] = {SHAKE};
    for (int i = 0; i < GAMECUBE_SOCKETS; i++) now[1 + i] = strengths[i] >= WEAKEST_SHAKE;
    if (memcmp(now, out, sizeof now) == 0) return 0;
    memcpy(out, now, sizeof now);
    return 1;
}
