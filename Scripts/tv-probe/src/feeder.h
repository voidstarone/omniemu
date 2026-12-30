// Sends a clip to a decoder in real time from its own thread.
#pragma once
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include "decoder.h"

typedef struct {
    const decoder *decoder;
    const clip *clip;
    FILE *log;             // one CSV line per frame
    int use_timestamps;    // 0 sends every frame with timestamp 0
    atomic_int flash_on;   // 1 while flash frames are being sent; the interface copies it
    atomic_int running;
    atomic_int failed;
    pthread_t thread;
} feeder;

int feeder_start(feeder *f);
void feeder_stop(feeder *f);
