#include "feeder.h"
#include <time.h>

static int64_t now_ns(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec * 1000000000LL + t.tv_nsec;
}
static void sleep_until(int64_t ns) {
    struct timespec t = {ns / 1000000000LL, ns % 1000000000LL};
    while (clock_nanosleep(CLOCK_MONOTONIC, TIMER_ABSTIME, &t, NULL) != 0) {}
}

static void *run(void *argument) {
    feeder *f = argument;
    const clip *c = f->clip;
    int64_t start = now_ns();
    int was_flash = 0;

    fprintf(f->log, "frame,due_us,submitted_us,submit_took_us,bytes,flash_start,queued\n");
    for (int64_t n = 0; atomic_load(&f->running); n++) {
        int64_t due = start + n * 1000000000LL / c->fps;
        sleep_until(due);

        const clip_frame *frame = &c->frames[n % c->count];
        int flash_start = frame->flash && !was_flash;
        was_flash = frame->flash;

        int64_t before = now_ns();
        atomic_store(&f->flash_on, frame->flash);
        int64_t pts = f->use_timestamps ? (due - start) : 0;
        if (f->decoder->submit(frame->data, frame->size, pts) != 0) {
            fprintf(stderr, "submit frame %lld: %s\n", (long long)n, f->decoder->error());
            atomic_store(&f->failed, 1);
            break;
        }
        int64_t after = now_ns();
        fprintf(f->log, "%lld,%lld,%lld,%lld,%u,%d,%d\n", (long long)n,
                (long long)(due - start) / 1000, (long long)(before - start) / 1000,
                (long long)(after - before) / 1000, frame->size, flash_start, f->decoder->queued());
        if (n % c->fps == 0) fflush(f->log);
    }
    return NULL;
}

int feeder_start(feeder *f) {
    atomic_store(&f->flash_on, 0);
    atomic_store(&f->failed, 0);
    atomic_store(&f->running, 1);
    if (pthread_create(&f->thread, NULL, run, f) == 0) return 0;
    atomic_store(&f->running, 0);
    return -1;
}
void feeder_stop(feeder *f) {
    if (!atomic_exchange(&f->running, 0)) return;
    pthread_join(f->thread, NULL);
}
