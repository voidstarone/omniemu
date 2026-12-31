// Hears what is pressed on the Mac's pads, on a thread of its own. The Mac answers when there is something to tell,
// and gives this TV the pads for as long as it is asked.
#pragma once
#include <pthread.h>
#include "link.h"
#include "pads.h"

typedef struct {
    pthread_t thread;
    pthread_mutex_t lock;
    mac_link *mac;
    int runs, is_away;
    pad_place place;
    int lends; // the Mac wants to hear of the TV's own pads
    pad_presses pressed; // not taken yet
} pad_link;

int pad_link_start(pad_link *l, mac_link *mac); // 0 on success; `l` and `mac` have to stay
void pad_link_stop(pad_link *l);
void pad_link_rest(pad_link *l, int is_away); // while the app is not in front, the Mac has its pads
pad_place pad_link_place(pad_link *l);
int pad_link_lends(pad_link *l);
pad_presses pad_link_take(pad_link *l);
