#include "packet.h"
#include <string.h>

uint16_t read_u16(const uint8_t *p) { return (uint16_t)(p[0] | p[1] << 8); }
uint32_t read_u32(const uint8_t *p) { return read_u16(p) | (uint32_t)read_u16(p + 2) << 16; }
void write_u16(uint8_t *p, uint16_t v) { p[0] = (uint8_t)v; p[1] = (uint8_t)(v >> 8); }
void write_u32(uint8_t *p, uint32_t v) { write_u16(p, (uint16_t)v); write_u16(p + 2, (uint16_t)(v >> 16)); }

int packet_read(const uint8_t *d, size_t size, packet *out) {
    if (size < PACKET_HEADER || size > PACKET_HEADER + PACKET_PAYLOAD || read_u32(d) != PACKET_MAGIC) return -1;
    *out = (packet){.session = read_u32(d + 4), .type = d[8], .flags = d[9], .number = read_u32(d + 12),
                    .part = read_u16(d + 16), .parts = read_u16(d + 18),
                    .payload = d + PACKET_HEADER, .size = size - PACKET_HEADER};
    return 0;
}

size_t packet_write(const packet *p, uint8_t *out) {
    write_u32(out, PACKET_MAGIC);
    write_u32(out + 4, p->session);
    out[8] = p->type;
    out[9] = p->flags;
    write_u16(out + 10, 0);
    write_u32(out + 12, p->number);
    write_u16(out + 16, p->part);
    write_u16(out + 18, p->parts);
    if (p->size) memcpy(out + PACKET_HEADER, p->payload, p->size);
    return PACKET_HEADER + p->size;
}
