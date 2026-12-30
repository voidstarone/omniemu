// Measures how long this TV takes to show a video frame. See README.md.
#include <libgen.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>
#include <unistd.h>
#include "feeder.h"
#include "screen.h"

#define APP_ID "com.omniemu.tvprobe"
// The TV only gives the video plane to an app that is already on screen.
enum { FRAMES_BEFORE_VIDEO = 90, PRESS_SHOWN_FRAMES = 15, TIME_LIMIT_S = 45 * 60 };

static const char *const TESTS[] = {
    "h264-1080p60", "hevc-1080p60", "h264-1440p120", "hevc-1440p120",
};
enum { TEST_COUNT = sizeof TESTS / sizeof *TESTS };

typedef struct { clip clip; FILE *log; feeder feeder; int open; } session;

static void session_stop(session *s) {
    feeder_stop(&s->feeder);
    if (s->open) s->feeder.decoder->close();
    if (s->log) fclose(s->log);
    clip_free(&s->clip);
    *s = (session){0};
}

static int session_start(session *s, const decoder *d, const char *dir, int test, int timestamps) {
    char path[PATH_MAX];
    snprintf(path, sizeof path, "%s/clips/%s.tvp", dir, TESTS[test]);
    if (clip_load(path, &s->clip) != 0) { fprintf(stderr, "cannot read %s\n", path); return -1; }
    snprintf(path, sizeof path, "/tmp/tvprobe-%s-%s-%ld.csv", TESTS[test],
             timestamps ? "pts" : "nopts", (long)time(NULL));
    if (!(s->log = fopen(path, "w"))) { perror(path); return -1; }
    if (d->open(&s->clip) != 0) { fprintf(stderr, "open %s: %s\n", TESTS[test], d->error()); return -1; }
    s->open = 1;
    s->feeder.decoder = d;
    s->feeder.clip = &s->clip;
    s->feeder.log = s->log;
    s->feeder.use_timestamps = timestamps;
    return feeder_start(&s->feeder);
}

int main(void) {
    char self[PATH_MAX];
    ssize_t length = readlink("/proc/self/exe", self, sizeof self - 1);
    if (length < 0) return 1;
    self[length] = 0;
    const char *dir = dirname(self);
    if (!freopen("/tmp/tvprobe.log", "w", stderr)) return 1;
    setvbuf(stderr, NULL, _IOLBF, 0);

    if (screen_open() != 0) return 1;
    for (int i = 0; i < FRAMES_BEFORE_VIDEO; i++) { screen_poll(); screen_draw(0, 0, 0, 0, 0); }
    const decoder *d = ndl_decoder(APP_ID);
    session current = {0};
    int test = 0, timestamps = 0, quit = 0, pressed = 0;
    int failed = !d || session_start(&current, d, dir, test, timestamps) != 0;
    time_t end = time(NULL) + TIME_LIMIT_S;

    while (!quit && time(NULL) < end) {
        int restart = 0;
        switch (screen_poll()) {
        case KEY_QUIT: quit = 1; break;
        case KEY_PRESS: pressed = PRESS_SHOWN_FRAMES; break;
        case KEY_NEXT: test = (test + 1) % TEST_COUNT; restart = 1; break;
        case KEY_PREVIOUS: test = (test + TEST_COUNT - 1) % TEST_COUNT; restart = 1; break;
        case KEY_TIMESTAMPS: timestamps = !timestamps; restart = 1; break;
        case KEY_NONE: break;
        }
        if (restart && d) {
            session_stop(&current);
            failed = session_start(&current, d, dir, test, timestamps) != 0;
        }
        if (pressed) pressed--;
        screen_draw(atomic_load(&current.feeder.flash_on), pressed > 0, test + 1, timestamps,
                    failed || atomic_load(&current.feeder.failed));
    }
    session_stop(&current);
    if (d) d->shutdown();
    screen_close();
    return 0;
}
