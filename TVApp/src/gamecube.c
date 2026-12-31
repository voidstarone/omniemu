#include "gamecube.h"
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <linux/usbdevice_fs.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>

#define USB_DEVICES "/sys/bus/usb/devices"
enum { VENDOR = 0x057E, PRODUCT = 0x0337, INTERFACE = 0, IN = 0x81, OUT = 0x02, START = 0x13, REPORT_NUMBER = 0x21,
       TIMEOUT_MS = 100, LOOK_EVERY_US = 1000000, OWNER = 1 << 24 }; // no number of SDL's is as high

static int number_in(const char *device, const char *name, int base) {
    char path[320], text[16] = {0};
    snprintf(path, sizeof path, USB_DEVICES "/%s/%s", device, name);
    int fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return -1;
    ssize_t length = read(fd, text, sizeof text - 1);
    close(fd);
    return length > 0 ? (int)strtol(text, NULL, base) : -1;
}

// Returns 1 with the path of an adapter.
static int find_adapter(char *path, size_t size) {
    DIR *all = opendir(USB_DEVICES);
    if (!all) return 0;
    int is_found = 0;
    for (struct dirent *d; !is_found && (d = readdir(all));) {
        if (number_in(d->d_name, "idVendor", 16) != VENDOR || number_in(d->d_name, "idProduct", 16) != PRODUCT) continue;
        snprintf(path, size, "/dev/bus/usb/%03d/%03d", number_in(d->d_name, "busnum", 10), number_in(d->d_name, "devnum", 10));
        is_found = 1;
    }
    closedir(all);
    return is_found;
}

static int transfer(int fd, unsigned endpoint, uint8_t *data, unsigned size) {
    struct usbdevfs_bulktransfer t = {.ep = endpoint, .len = size, .timeout = TIMEOUT_MS, .data = data};
    return ioctl(fd, USBDEVFS_BULK, &t);
}

static int open_adapter(const char *path) {
    int fd = open(path, O_RDWR | O_CLOEXEC);
    if (fd < 0) return -1;
    struct usbdevfs_disconnect_claim claim = {.interface = INTERFACE};
    uint8_t start = START;
    if (ioctl(fd, USBDEVFS_DISCONNECT_CLAIM, &claim) == 0 && transfer(fd, OUT, &start, 1) == 1) return fd;
    int trouble = errno;
    close(fd);
    errno = trouble;
    return -1;
}

static void shake(gamecube *g, int fd, uint8_t told[GAMECUBE_SHAKE]) {
    uint8_t strengths[GAMECUBE_SOCKETS];
    for (int i = 0; i < GAMECUBE_SOCKETS; i++) strengths[i] = pad_board_strength(g->board, OWNER + i);
    if (gamecube_shake(strengths, told)) transfer(fd, OUT, told, GAMECUBE_SHAKE);
}

// Until it is unplugged or the app ends.
static void follow(gamecube *g, int fd) {
    gamecube_rest rests[GAMECUBE_SOCKETS] = {0};
    uint8_t report[GAMECUBE_REPORT];
    uint8_t told[GAMECUBE_SHAKE] = {0}, none[GAMECUBE_SOCKETS] = {0};
    gamecube_shake(none, told);
    while (atomic_load(&g->runs)) {
        shake(g, fd, told);
        int size = transfer(fd, IN, report, sizeof report);
        if (size < 0 && (errno == ETIMEDOUT || errno == EINTR)) continue;
        if (size < 0) break;
        if (size != GAMECUBE_REPORT || report[0] != REPORT_NUMBER) continue;
        for (int i = 0; i < GAMECUBE_SOCKETS; i++) {
            pad_state s;
            if (gamecube_read(report, i, &rests[i], &s)) pad_board_put(g->board, OWNER + i, &s);
            else pad_board_remove(g->board, OWNER + i);
        }
    }
    if (gamecube_shake(none, told)) transfer(fd, OUT, told, sizeof told);
    for (int i = 0; i < GAMECUBE_SOCKETS; i++) pad_board_remove(g->board, OWNER + i);
}

static void *run(void *argument) {
    gamecube *g = argument;
    int has_told = 0;
    while (atomic_load(&g->runs)) {
        char path[64];
        int fd = -1;
        if (!find_adapter(path, sizeof path)) has_told = 0;
        else if ((fd = open_adapter(path)) < 0 && !has_told) {
            has_told = 1;
            fprintf(stderr, "GameCube adapter %s: %s\n", path, strerror(errno));
        }
        if (fd >= 0) { follow(g, fd); close(fd); }
        if (atomic_load(&g->runs)) usleep(LOOK_EVERY_US);
    }
    return NULL;
}

int gamecube_start(gamecube *g, pad_board *board) {
    g->board = board;
    atomic_store(&g->runs, 1);
    if (pthread_create(&g->thread, NULL, run, g) == 0) return 0;
    atomic_store(&g->runs, 0);
    return -1;
}

void gamecube_stop(gamecube *g) {
    if (atomic_exchange(&g->runs, 0)) pthread_join(g->thread, NULL);
}
