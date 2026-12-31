// Receives the game from the Mac on its own thread, and tells the Mac how that goes.
#pragma once
#include <netinet/in.h>
#include <pthread.h>
#include <stdatomic.h>
#include "assembler.h"
#include "camera.h"
#include "decoder.h"
#include "gun_board.h"
#include "guns.h"
#include "pad_board.h"
#include "sound_buffer.h"

typedef enum { RECEIVER_WAITING, RECEIVER_PLAYING, RECEIVER_SILENT, RECEIVER_FAILED } receiver_state;

typedef struct {
    const decoder *decoder;
    sound_buffer *sound;
    atomic_int state;   // receiver_state
    atomic_int running, quits, pauses;
    gun_board board; // the guns, for the library
    pad_board *pads; // set before the start
    // The rest belongs to the thread.
    pthread_t thread;
    int socket;
    struct sockaddr_in mac;
    uint32_t session, ended_session;
    int has_session, is_open;
    assembler frames;
    guns guns;
    gun_gate gates[GUN_SLOTS];
    int told_pause;
    uint32_t gun_number;
    pad_gate pad_gates[PAD_SLOTS];
    uint32_t pad_number;
    int64_t last_pad_ms[PAD_SLOTS];
    int64_t shakes_ms; // when the Mac last told of the pads' motors; 0 for not at all
    camera camera;
    uint32_t image_number;
    uint8_t image[CAMERA_IMAGE_SIZE];
    int64_t camera_wanted_ms; // when the Mac last said so; 0 for not at all
    int64_t last_gun_ms[GUN_SLOTS], last_guns_follow_ms;
    int64_t last_packet_ms, last_status_ms;
} receiver;

int receiver_start(receiver *r); // 0 on success
void receiver_quit_game(receiver *r); // tells the Mac, and waits for the next game
void receiver_pause(receiver *r, int is_paused); // the game waits, and the guns are not its own meanwhile
void receiver_stop(receiver *r);
