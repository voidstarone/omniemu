#include "guns.h"
#include <errno.h>
#include <fcntl.h>
#include <linux/input.h>
#include <stdio.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>

void guns_init(guns *g) { memset(g, 0, sizeof *g); }

static void let_go(guns *g) {
    for (int i = 0; i < g->count; i++) {
        ioctl(g->nodes[i].fd, EVIOCGRAB, 0);
        close(g->nodes[i].fd);
    }
    if (g->count) fprintf(stderr, "guns let go\n");
    g->count = 0;
    memset(g->is_there, 0, sizeof g->is_there);
}

static int player_of(int product) { return product == 0x5751 || product == 0x5741 ? 2 : 1; }

// Returns 0 if somebody else still has the node.
static int take(guns *g, int slot, const char *path) {
    if (g->count >= GUN_NODES) return 1;
    int fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0) { fprintf(stderr, "%s: %s\n", path, strerror(errno)); return 1; }
    if (ioctl(fd, EVIOCGRAB, 1) != 0) {
        int is_busy = errno == EBUSY;
        close(fd);
        return !is_busy;
    }
    gun *own = &g->guns[slot];
    if (!g->is_there[slot]) {
        struct input_id id = {0};
        ioctl(fd, EVIOCGID, &id);
        gun_init(own, player_of(id.product)); // a guess until a key shows which set it is
        g->is_there[slot] = 1;
    }
    // Only the mouse aims; the joystick has these axes too.
    uint8_t keys[KEY_MAX / 8 + 1] = {0};
    int aims = ioctl(fd, EVIOCGBIT(EV_KEY, sizeof keys), keys) >= 0 && (keys[BTN_LEFT / 8] >> (BTN_LEFT % 8) & 1);
    for (int axis = 0; aims && axis < 2; axis++) {
        struct input_absinfo info;
        if (ioctl(fd, EVIOCGABS(axis), &info) != 0 || info.maximum <= info.minimum) { aims = 0; break; }
        own->low[axis] = info.minimum;
        own->high[axis] = info.maximum;
        own->aim[axis] = info.value;
    }
    g->nodes[g->count].fd = fd;
    g->nodes[g->count].slot = slot;
    g->nodes[g->count].aims = aims;
    g->count++;
    fprintf(stderr, "gun %d: %s%s\n", slot + 1, path, aims ? ", aims" : "");
    return 1;
}

void guns_follow(guns *g) {
    char text[sizeof g->list];
    ssize_t length = 0;
    int fd = open(GUNS_LIST, O_RDONLY | O_CLOEXEC);
    if (fd >= 0) {
        length = read(fd, text, sizeof text - 1);
        close(fd);
    }
    text[length > 0 ? length : 0] = 0;
    if (strcmp(text, g->list) == 0) return;

    let_go(g);
    strcpy(g->list, text);
    int is_busy = 0;
    char *rest = NULL;
    for (char *line = strtok_r(text, "\n", &rest); line; line = strtok_r(NULL, "\n", &rest)) {
        int slot;
        char path[128];
        if (sscanf(line, "%d %127s", &slot, path) == 2 && slot >= 0 && slot < GUN_SLOTS &&
            strncmp(path, "/dev/input/event", 16) == 0 && !take(g, slot, path)) is_busy = 1;
    }
    if (is_busy) { // all of it again next time
        let_go(g);
        g->list[0] = 0;
    }
}

int guns_watch(const guns *g, struct pollfd *out) {
    for (int i = 0; i < g->count; i++) out[i] = (struct pollfd){.fd = g->nodes[i].fd, .events = POLLIN};
    return g->count;
}

void guns_read(guns *g, const struct pollfd *polled, int count, gun_change changes[GUN_SLOTS]) {
    memset(changes, 0, sizeof(gun_change) * GUN_SLOTS);
    int is_gone = 0;
    for (int i = 0; i < count; i++) {
        if (!polled[i].revents) continue;
        int slot = g->nodes[i].slot;
        struct input_event events[64];
        ssize_t size = read(polled[i].fd, events, sizeof events);
        if (size == 0 || (size < 0 && errno != EAGAIN && errno != EINTR)) is_gone = 1;
        for (ssize_t e = 0; e < size / (ssize_t)sizeof *events; e++) {
            if (events[e].type == EV_ABS && !g->nodes[i].aims) continue;
            if (events[e].type == EV_KEY && events[e].value < 2) fprintf(stderr, "gun %d: key %d %s at %ld.%03ld\n", slot + 1, events[e].code, events[e].value ? "down" : "up", (long)events[e].time.tv_sec, (long)events[e].time.tv_usec / 1000);
            gun_change change = gun_event(&g->guns[slot], events[e].type, events[e].code, events[e].value);
            if (change > changes[slot]) changes[slot] = change;
        }
    }
    // Unplugged or starting again: it is listed anew, with another id.
    if (is_gone) let_go(g);
}

void guns_close(guns *g) {
    let_go(g);
    guns_init(g);
}
