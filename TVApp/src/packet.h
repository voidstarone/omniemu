// The packets between OmniEmu on the Mac and this app. All numbers are little endian.
// Sources/LibretroPlayerLib/StreamPacket.swift is the other end; change both together.
#pragma once
#include <stddef.h>
#include <stdint.h>

enum {
    PACKET_PORT = 48110,
    PACKET_HEADER = 20,
    PACKET_PAYLOAD = 1200, // of every part but the last
    STATUS_PAYLOAD = 16, // its last bytes: needs a key frame, is paused, has a camera, 0
    HELLO_PAYLOAD = 12,
    GUN_PAYLOAD = 12, // the slot, then the report of `gun.h`
};
#define PACKET_MAGIC 0x314D454Fu // "OEM1"

typedef enum {
    PACKET_HELLO = 1, PACKET_VIDEO = 2, PACKET_SOUND = 3, PACKET_BYE = 4, // from the Mac
    PACKET_CAMERA_WANTED = 5, // repeated while the game looks
    PACKET_PAD_SHAKES = 6, // how strongly each pad shakes, by slot; repeated like the last one
    PACKET_STATUS = 16, PACKET_QUIT = 17, PACKET_GUN = 18, PACKET_CAMERA = 19, // from the TV; the last one is part of a JPEG
    PACKET_PAD = 20, // also from the TV, the report of `pad.h`
} packet_type;
enum { FLAG_KEY_FRAME = 1 };

typedef struct {
    uint32_t session;
    uint8_t type, flags;
    uint32_t number; // of the frame
    uint16_t part, parts;
    const uint8_t *payload;
    size_t size;
} packet;

int packet_read(const uint8_t *data, size_t size, packet *out); // 0 on success
size_t packet_write(const packet *p, uint8_t *out);              // out holds header and payload

uint16_t read_u16(const uint8_t *p);
uint32_t read_u32(const uint8_t *p);
void write_u16(uint8_t *p, uint16_t v);
void write_u32(uint8_t *p, uint32_t v);
