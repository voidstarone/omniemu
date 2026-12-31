// A webcam plugged into the TV, on a thread of its own. It runs only while the game on the Mac looks through it.
#pragma once
#include <pthread.h>
#include <stddef.h>
#include <stdint.h>

enum { CAMERA_IMAGE_SIZE = 512 << 10 };

typedef struct {
    pthread_t thread;
    pthread_mutex_t lock;
    pthread_cond_t wake;
    int runs, is_wanted, is_there;
    uint8_t image[CAMERA_IMAGE_SIZE]; // the latest one, as JPEG
    size_t size; // 0 once it is taken
} camera;

int camera_start(camera *c); // 0 on success
void camera_stop(camera *c);
void camera_want(camera *c, int is_wanted);
int camera_is_there(camera *c); // without switching it on
size_t camera_take(camera *c, uint8_t *out); // `out` holds CAMERA_IMAGE_SIZE; 0 without a new image
