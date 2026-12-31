#include "pad_loan.h"
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include "http.h"

enum { LOOK_EVERY_US = 20000, REPEAT_AFTER_LOOKS = 25, REST_US = 100000 };

static void *run(void *argument) {
    pad_loan *l = argument;
    char told[LOAN_PATH] = "";
    int looks = 0;
    while (atomic_load(&l->runs)) {
        struct in_addr address;
        char key[KEY_SIZE], path[LOAN_PATH];
        if (!pad_link_lends(l->link) || !link_who(l->mac, &address, key)) { told[0] = 0; usleep(REST_US); continue; }
        pad_slot pads[PAD_SLOTS];
        pad_board_look(l->board, pads);
        pad_loan_path(pads, path);
        if (strcmp(path, told) != 0 || ++looks >= REPEAT_AFTER_LOOKS) {
            http_answer a = http_ask(address, key, "POST", path);
            free(a.body);
            strcpy(told, path);
            looks = 0;
        }
        usleep(LOOK_EVERY_US);
    }
    return NULL;
}

int pad_loan_start(pad_loan *l, mac_link *mac, pad_link *link, pad_board *board) {
    l->mac = mac;
    l->link = link;
    l->board = board;
    atomic_store(&l->runs, 1);
    if (pthread_create(&l->thread, NULL, run, l) == 0) return 0;
    atomic_store(&l->runs, 0);
    return -1;
}

// As with `pad_link_stop`, the Mac may take too long to wait for.
void pad_loan_stop(pad_loan *l) {
    if (atomic_exchange(&l->runs, 0)) pthread_detach(l->thread);
}
