#include "receiver.h"
#include <arpa/inet.h>
#include <errno.h>
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>

enum { STATUS_EVERY_FRAMES = 15, STATUS_EVERY_MS = 250, KEY_REQUEST_EVERY_MS = 40, SILENT_AFTER_MS = 2000, GIVE_UP_AFTER_MS = 15000,
       RECEIVE_BUFFER = 4 << 20, TIMEOUT_MS = 20, PACKETS_AT_ONCE = 16,
       GUN_MOVES_EVERY_MS = 4, PAD_REPEATS_EVERY_MS = 50, GUN_REPEATS_EVERY_MS = 50, GUNS_FOLLOW_EVERY_MS = 50, CAMERA_WANTED_FOR_MS = 1500,
       SHAKES_FOR_MS = 1000,
       FIRST_GUN = 2 }; // of what is watched, after the network and the pads

static int64_t now_ms(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec * 1000LL + t.tv_nsec / 1000000;
}

static void send_numbered(receiver *r, packet_type type, uint32_t number, const uint8_t *payload, size_t size) {
    uint8_t out[PACKET_HEADER + STATUS_PAYLOAD];
    packet p = {.session = r->session, .type = (uint8_t)type, .number = number, .parts = 1,
                .payload = payload, .size = size};
    size_t length = packet_write(&p, out);
    sendto(r->socket, out, length, 0, (struct sockaddr *)&r->mac, sizeof r->mac);
}

// The Mac keeps saying so while its game looks.
static void send_camera(receiver *r) {
    int is_wanted = r->has_session && r->camera_wanted_ms && now_ms() - r->camera_wanted_ms < CAMERA_WANTED_FOR_MS;
    camera_want(&r->camera, is_wanted);
    size_t size = is_wanted ? camera_take(&r->camera, r->image) : 0;
    if (!size) return;
    r->image_number++;
    uint16_t parts = (uint16_t)((size + PACKET_PAYLOAD - 1) / PACKET_PAYLOAD);
    for (uint16_t i = 0; i < parts; i++) {
        size_t start = (size_t)i * PACKET_PAYLOAD, left = size - start;
        uint8_t out[PACKET_HEADER + PACKET_PAYLOAD];
        packet p = {.session = r->session, .type = PACKET_CAMERA, .number = r->image_number, .part = i, .parts = parts,
                    .payload = r->image + start, .size = left < PACKET_PAYLOAD ? left : PACKET_PAYLOAD};
        sendto(r->socket, out, packet_write(&p, out), 0, (struct sockaddr *)&r->mac, sizeof r->mac);
    }
}

static void send_packet(receiver *r, packet_type type, const uint8_t *payload, size_t size) {
    send_numbered(r, type, r->frames.last, payload, size);
}

// The whole state every time, so that the next packet makes up for a lost one.
static void send_guns(receiver *r, const gun_change changes[GUN_SLOTS]) {
    int64_t now = now_ms();
    for (int i = 0; i < GUN_SLOTS; i++) {
        int64_t since = now - r->last_gun_ms[i];
        if (!r->guns.is_there[i] || !(changes[i] == GUN_PRESSED || since >= GUN_REPEATS_EVERY_MS ||
                                      (changes[i] == GUN_MOVED && since >= GUN_MOVES_EVERY_MS))) continue;
        uint8_t payload[GUN_PAYLOAD] = {(uint8_t)(i + 1)};
        gun_report(&r->guns.guns[i], payload + 1);
        gun_gate_pass(&r->gates[i], atomic_load(&r->pauses), payload + 1);
        send_numbered(r, PACKET_GUN, ++r->gun_number, payload, sizeof payload);
        r->last_gun_ms[i] = now;
    }
}

// As with the guns.
static void send_pads(receiver *r) {
    pad_slot pads[PAD_SLOTS];
    pad_board_take(r->pads, pads);
    int64_t now = now_ms();
    for (int i = 0; i < PAD_SLOTS; i++) {
        if (!pads[i].is_there || (!pads[i].has_changed && now - r->last_pad_ms[i] < PAD_REPEATS_EVERY_MS)) continue;
        pad_gate_pass(&r->pad_gates[i], atomic_load(&r->pauses), &pads[i].state);
        uint8_t payload[PAD_REPORT];
        pad_report(&pads[i].state, i + 1, payload);
        send_numbered(r, PACKET_PAD, ++r->pad_number, payload, sizeof payload);
        r->last_pad_ms[i] = now;
    }
}

static void send_status(receiver *r) {
    uint8_t s[STATUS_PAYLOAD] = {0};
    int queued = r->is_open ? r->decoder->queued() : -1;
    write_u32(s, r->frames.delivered);
    write_u32(s + 4, r->frames.lost);
    write_u16(s + 8, (uint16_t)(int16_t)queued);
    write_u16(s + 10, (uint16_t)(sound_buffer_waiting(r->sound) * 1000 / SOUND_RATE));
    s[12] = (uint8_t)(r->is_open && r->frames.needs_key);
    s[13] = (uint8_t)(r->told_pause = atomic_load(&r->pauses));
    s[14] = (uint8_t)camera_is_there(&r->camera);
    send_packet(r, PACKET_STATUS, s, sizeof s);
    r->last_status_ms = now_ms();
}

static void rest_pads(receiver *r) {
    r->shakes_ms = 0;
    pad_board_rest(r->pads);
}

static void end_game(receiver *r, int tell_mac) {
    if (!r->has_session) return;
    for (int i = 0; tell_mac && i < 3; i++) send_packet(r, PACKET_QUIT, NULL, 0);
    if (r->is_open) r->decoder->close();
    fprintf(stderr, "ended: %u frames, %u lost\n", r->frames.delivered, r->frames.lost);
    r->is_open = r->has_session = 0;
    r->camera_wanted_ms = 0;
    rest_pads(r);
    r->ended_session = r->session;
    atomic_store(&r->state, RECEIVER_WAITING);
}

static void fail(receiver *r, const char *what) {
    fprintf(stderr, "%s: %s\n", what, r->decoder->error());
    atomic_store(&r->state, RECEIVER_FAILED);
}

static void on_frame(void *context, const uint8_t *data, size_t size, uint32_t number) {
    receiver *r = context;
    if (r->is_open && r->decoder->submit(data, (uint32_t)size, 0) != 0) {
        fail(r, "submit");
        r->decoder->close();
        r->is_open = 0;
    }
    if (number % STATUS_EVERY_FRAMES == 0) {
        r->frames.last = number; // the Mac times this answer
        send_status(r);
    }
}

static void on_hello(receiver *r, const packet *p, const struct sockaddr_in *from) {
    if (p->size < HELLO_PAYLOAD) return;
    if (r->has_session && r->session == p->session) return;
    if (r->ended_session && r->ended_session == p->session) return; // it has not heard yet
    if (r->is_open) r->decoder->close();
    r->is_open = 0;
    rest_pads(r); // of the game before
    r->session = p->session;
    r->mac = *from;
    r->has_session = 1;
    assembler_reset(&r->frames);
    for (int i = 0; i < GUN_SLOTS; i++) r->gates[i].is_shut = 1;
    for (int i = 0; i < PAD_SLOTS; i++) r->pad_gates[i].is_shut = 1;
    video_format format = {read_u32(p->payload), read_u32(p->payload + 4), (video_codec)read_u32(p->payload + 8)};
    if (!format.width || !format.height || format.width > 3840 || format.height > 2160 ||
        (format.codec != VIDEO_H264 && format.codec != VIDEO_HEVC)) return;
    fprintf(stderr, "game from %s, %ux%u\n", inet_ntoa(from->sin_addr), format.width, format.height);
    if (r->decoder->open(&format) != 0) { fail(r, "open"); return; }
    r->is_open = 1;
    atomic_store(&r->state, RECEIVER_PLAYING);
    send_status(r);
}

static void on_packet(receiver *r, const packet *p, const struct sockaddr_in *from) {
    if (p->type == PACKET_HELLO) { on_hello(r, p, from); r->last_packet_ms = now_ms(); return; }
    if (!r->has_session || p->session != r->session || from->sin_addr.s_addr != r->mac.sin_addr.s_addr) return;
    r->last_packet_ms = now_ms();
    if (atomic_load(&r->state) == RECEIVER_SILENT) atomic_store(&r->state, RECEIVER_PLAYING);
    switch (p->type) {
    case PACKET_VIDEO: assembler_add(&r->frames, p); break;
    case PACKET_SOUND: sound_buffer_write(r->sound, p->payload, p->size / 4); break;
    case PACKET_BYE: end_game(r, 0); break;
    case PACKET_CAMERA_WANTED: r->camera_wanted_ms = now_ms(); break;
    case PACKET_PAD_SHAKES:
        if (p->size < PAD_SLOTS) break;
        pad_board_shake(r->pads, p->payload);
        r->shakes_ms = now_ms();
        break;
    }
}

static void *run(void *argument) {
    receiver *r = argument;
    uint8_t data[PACKET_HEADER + PACKET_PAYLOAD + 1];
    while (atomic_load(&r->running)) {
        struct pollfd watched[FIRST_GUN + GUN_NODES] = {{.fd = r->socket, .events = POLLIN}, {.fd = r->pads->wake[0], .events = POLLIN}};
        int guns_watched = guns_watch(&r->guns, watched + FIRST_GUN);
        poll(watched, (nfds_t)(FIRST_GUN + guns_watched), TIMEOUT_MS);

        // First, as the Mac waits for them and there is little to read.
        gun_change changes[GUN_SLOTS];
        guns_read(&r->guns, watched + FIRST_GUN, guns_watched, changes);
        for (int i = 0; i < GUN_SLOTS; i++) if (gun_hold_taps(&r->guns.guns[i], now_ms())) changes[i] = GUN_PRESSED;
        gun_board_put(&r->board, &r->guns);
        if (r->has_session) send_guns(r, changes);
        if (r->has_session) send_pads(r);
        else { pad_slot unused[PAD_SLOTS]; pad_board_take(r->pads, unused); }
        if (atomic_exchange(&r->quits, 0)) end_game(r, 1);

        struct sockaddr_in from;
        socklen_t length = sizeof from;
        ssize_t size;
        packet p;
        for (int i = 0; i < PACKETS_AT_ONCE &&
             (size = recvfrom(r->socket, data, sizeof data, MSG_DONTWAIT, (struct sockaddr *)&from, &length)) > 0; i++) {
            if (packet_read(data, (size_t)size, &p) == 0) on_packet(r, &p, &from);
            length = sizeof from;
        }
        if (now_ms() - r->last_guns_follow_ms >= GUNS_FOLLOW_EVERY_MS) {
            guns_follow(&r->guns);
            r->last_guns_follow_ms = now_ms();
        }
        send_camera(r);
        if (r->shakes_ms && now_ms() - r->shakes_ms > SHAKES_FOR_MS) rest_pads(r); // nobody left to end it
        if (!r->has_session) continue;
        int64_t now = now_ms();
        if (r->told_pause != atomic_load(&r->pauses)) send_status(r);
        int wants_key = r->is_open && r->frames.needs_key;
        if (now - r->last_status_ms >= (wants_key ? KEY_REQUEST_EVERY_MS : STATUS_EVERY_MS)) send_status(r);
        if (atomic_load(&r->state) == RECEIVER_PLAYING && now - r->last_packet_ms > SILENT_AFTER_MS)
            atomic_store(&r->state, RECEIVER_SILENT);
        if (now - r->last_packet_ms > GIVE_UP_AFTER_MS) end_game(r, 1);
    }
    return NULL;
}

int receiver_start(receiver *r) {
    guns_init(&r->guns);
    gun_board_init(&r->board);
    if (assembler_init(&r->frames, on_frame, r) != 0) return -1;
    r->socket = socket(AF_INET, SOCK_DGRAM, 0);
    if (r->socket < 0) { perror("socket"); return -1; }
    int buffer = RECEIVE_BUFFER;
#ifdef SO_RCVBUFFORCE
    if (setsockopt(r->socket, SOL_SOCKET, SO_RCVBUFFORCE, &buffer, sizeof buffer) != 0)
#endif
        setsockopt(r->socket, SOL_SOCKET, SO_RCVBUF, &buffer, sizeof buffer);
    struct sockaddr_in here = {.sin_family = AF_INET, .sin_port = htons(PACKET_PORT), .sin_addr.s_addr = htonl(INADDR_ANY)};
    if (bind(r->socket, (struct sockaddr *)&here, sizeof here) != 0) { perror("bind"); return -1; }
    socklen_t length = sizeof buffer;
    getsockopt(r->socket, SOL_SOCKET, SO_RCVBUF, &buffer, &length);
    fprintf(stderr, "waiting for a game, receive buffer %d\n", buffer);
    if (camera_start(&r->camera) != 0) return -1;
    atomic_store(&r->running, 1);
    if (pthread_create(&r->thread, NULL, run, r) == 0) return 0;
    atomic_store(&r->running, 0);
    camera_stop(&r->camera);
    return -1;
}

void receiver_quit_game(receiver *r) { atomic_store(&r->quits, 1); }

void receiver_pause(receiver *r, int is_paused) { atomic_store(&r->pauses, is_paused); }

void receiver_stop(receiver *r) {
    if (!atomic_exchange(&r->running, 0)) return;
    pthread_join(r->thread, NULL);
    end_game(r, 1);
    camera_stop(&r->camera);
    guns_close(&r->guns);
    close(r->socket);
    assembler_free(&r->frames);
}
