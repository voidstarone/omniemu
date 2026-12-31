#include "pad.h"
#include "packet.h"

void pad_report(const pad_state *s, int slot, uint8_t out[PAD_REPORT]) {
    out[0] = (uint8_t)slot;
    out[1] = (uint8_t)s->model;
    write_u16(out + 2, s->buttons);
    for (int i = 0; i < 4; i++) write_u16(out + 4 + i * 2, (uint16_t)s->sticks[i]);
    out[12] = s->triggers[0];
    out[13] = s->triggers[1];
}

void pad_gate_pass(pad_gate *gate, int menu_is_open, pad_state *s) {
    if (menu_is_open) gate->is_shut = 1;
    else if (!s->buttons) gate->is_shut = 0;
    if (gate->is_shut) *s = (pad_state){.model = s->model};
}
