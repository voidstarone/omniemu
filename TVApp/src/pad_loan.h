// Tells the Mac what the TV's pads do while one of its screens sets controls, on a thread of its own.
#pragma once
#include <stdatomic.h>
#include "pad_board.h"
#include "pad_link.h"

enum { LOAN_PATH = 256 };

typedef struct {
    pthread_t thread;
    atomic_int runs;
    mac_link *mac;
    pad_link *link; // hears whether the Mac wants to know
    pad_board *board;
} pad_loan;

int pad_loan_start(pad_loan *l, mac_link *mac, pad_link *link, pad_board *board); // 0 on success; all have to stay
void pad_loan_stop(pad_loan *l);
void pad_loan_path(const pad_slot pads[PAD_SLOTS], char out[LOAN_PATH]); // what the Mac is asked to take
