// Puts frames back together from their parts and hands them on in order. After a loss it
// waits for a key frame, as nothing before one can be decoded right.
#pragma once
#include "packet.h"

enum { ASSEMBLER_SLOTS = 4, ASSEMBLER_PARTS = 2048 };

typedef struct {
    uint32_t number;
    uint16_t parts, received;
    int used, key;
    size_t last_size;
    uint8_t *data;
    uint8_t has[ASSEMBLER_PARTS];
} assembler_slot;

typedef void (*frame_handler)(void *context, const uint8_t *data, size_t size, uint32_t number);

typedef struct {
    assembler_slot slots[ASSEMBLER_SLOTS];
    uint32_t next;     // the frame to hand on now
    int needs_key;
    uint32_t delivered, lost, last;
    frame_handler on_frame;
    void *context;
} assembler;

int assembler_init(assembler *a, frame_handler on_frame, void *context); // 0 on success
void assembler_reset(assembler *a);
void assembler_add(assembler *a, const packet *p);
void assembler_free(assembler *a);
