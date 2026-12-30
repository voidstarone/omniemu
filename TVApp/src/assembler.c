#include "assembler.h"
#include <stdlib.h>
#include <string.h>

int assembler_init(assembler *a, frame_handler on_frame, void *context) {
    memset(a, 0, sizeof *a);
    a->on_frame = on_frame;
    a->context = context;
    for (int i = 0; i < ASSEMBLER_SLOTS; i++) {
        if (!(a->slots[i].data = malloc((size_t)ASSEMBLER_PARTS * PACKET_PAYLOAD))) { assembler_free(a); return -1; }
    }
    a->needs_key = 1;
    return 0;
}

void assembler_reset(assembler *a) {
    for (int i = 0; i < ASSEMBLER_SLOTS; i++) a->slots[i].used = 0;
    a->next = a->delivered = a->lost = a->last = 0;
    a->needs_key = 1;
}

void assembler_free(assembler *a) {
    for (int i = 0; i < ASSEMBLER_SLOTS; i++) { free(a->slots[i].data); a->slots[i].data = NULL; }
}

static int is_older(uint32_t a, uint32_t b) { return (int32_t)(a - b) < 0; }
static int is_whole(const assembler_slot *s) { return s->used && s->received == s->parts; }

static void hand_on(assembler *a, assembler_slot *s) {
    a->on_frame(a->context, s->data, (size_t)(s->parts - 1) * PACKET_PAYLOAD + s->last_size, s->number);
    a->delivered++;
    a->last = s->number;
    a->next = s->number + 1;
    s->used = 0;
}

// `s` just became whole.
static void frame_arrived(assembler *a, assembler_slot *s) {
    if (s->number != a->next || a->needs_key) {
        if (s->key) {
            if (a->delivered) a->lost += s->number - a->next;
            a->needs_key = 0;
            hand_on(a, s);
        } else if (!a->needs_key && !is_older(s->number, a->next + 2)) {
            // One frame may overtake another, but not two.
            a->needs_key = 1;
        }
        if (a->needs_key) return;
    } else {
        hand_on(a, s);
    }
    for (assembler_slot *n = &a->slots[a->next % ASSEMBLER_SLOTS];
         is_whole(n) && n->number == a->next; n = &a->slots[a->next % ASSEMBLER_SLOTS]) hand_on(a, n);
}

void assembler_add(assembler *a, const packet *p) {
    if (!p->parts || p->parts > ASSEMBLER_PARTS || p->part >= p->parts || !p->size) return;
    if (p->part + 1 < p->parts && p->size != PACKET_PAYLOAD) return;
    if (a->delivered && is_older(p->number, a->next)) return;

    assembler_slot *s = &a->slots[p->number % ASSEMBLER_SLOTS];
    if (!s->used || s->number != p->number) {
        if (s->used && is_older(p->number, s->number)) return;
        // Its frame is four behind and will not get here any more.
        if (s->used && a->delivered && !is_older(s->number, a->next)) a->needs_key = 1;
        s->used = 1;
        s->number = p->number;
        s->parts = p->parts;
        s->received = 0;
        s->last_size = 0;
        s->key = (p->flags & FLAG_KEY_FRAME) != 0;
        memset(s->has, 0, sizeof s->has);
    }
    if (p->parts != s->parts || s->has[p->part]) return;
    s->has[p->part] = 1;
    s->received++;
    memcpy(s->data + (size_t)p->part * PACKET_PAYLOAD, p->payload, p->size);
    if (p->part + 1 == p->parts) s->last_size = p->size;
    if (is_whole(s)) frame_arrived(a, s);
}
