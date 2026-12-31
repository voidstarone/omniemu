/* Looks for both paks in one slot as games do with Nintendo's library. */
#include <assert.h>
#include <stdio.h>
#include <string.h>

#include "backends/api/rumble_backend.h"
#include "device/controllers/game_controller.h"
#include "device/controllers/paks/dualpak.h"
#include "device/controllers/paks/mempak.h"
#include "device/controllers/paks/rumblepak.h"

enum { BLOCK = 32 };
static uint8_t memory[0x8000];
static int is_shaking, orders;

/* A Controller Pak without a file behind it. */
static void nothing(void* pak) { (void)pak; }
static void read_memory(void* pak, uint16_t at, uint8_t* data, size_t size) { (void)pak; memcpy(data, memory + at, size); }
static void write_memory(void* pak, uint16_t at, const uint8_t* data, size_t size) {
    (void)pak;
    assert(at + size <= sizeof memory);
    memcpy(memory + at, data, size);
}
const struct pak_interface g_imempak = {"Memory pak", nothing, nothing, read_memory, write_memory};

static void shake(void* pad, enum rumble_action action) { (void)pad; is_shaking = action == RUMBLE_START; orders++; }
static const struct rumble_backend_interface motor = {shake};

static struct dualpak pak;
static void put(uint16_t at, uint8_t value) { uint8_t block[BLOCK]; memset(block, value, BLOCK); g_idualpak.write(&pak, at, block, BLOCK); }
static uint8_t get(uint16_t at) { uint8_t block[BLOCK]; g_idualpak.read(&pak, at, block, BLOCK); return block[BLOCK - 1]; }

/* osMotorInit */
static int finds_motor(void) {
    put(0x8000, 0xFE);
    if (get(0x8000) == 0xFE) return 0;
    put(0x8000, 0x80);
    return get(0x8000) == 0x80;
}

/* osPfsInitPak: selects the first bank, then checks that memory keeps what is written. */
static int finds_memory(void) {
    uint8_t old[BLOCK];
    put(0x8000, 0);
    if (get(0x8000) == 0x80) return 0;
    g_idualpak.read(&pak, 0, old, BLOCK);
    put(0, 0x5A);
    int keeps = get(0) == 0x5A;
    g_idualpak.write(&pak, 0, old, BLOCK);
    return keeps;
}

int main(void) {
    struct rumblepak rumble;
    struct mempak mempak;
    init_rumblepak(&rumble, NULL, &motor);
    init_dualpak(&pak, &mempak, &rumble);
    g_idualpak.plug(&pak);
    for (size_t i = 0; i < sizeof memory; i++) memory[i] = (uint8_t)(i * 7);
    uint8_t before[sizeof memory];
    memcpy(before, memory, sizeof memory);

    /* In either order, and again after the other. */
    assert(finds_motor() && finds_memory() && finds_motor() && finds_memory());
    put(0xC000, 1);
    assert(is_shaking && get(0x100) == before[0x11F]);
    assert(finds_memory() && is_shaking);
    put(0xC000, 0);
    assert(!is_shaking && memcmp(before, memory, sizeof memory) == 0);

    put(0x7FE0, 9);
    assert(memory[0x7FFF] == 9 && memory[0x7FDF] == before[0x7FDF]);

    put(0xC000, 1);
    g_idualpak.unplug(&pak);
    assert(!is_shaking && orders > 0);
    puts("dual pak tests passed");
    return 0;
}
