#include "keys.h"
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

// Outlives a restart of the TV and a new version of the app. /media/internal is read-only in the app's sandbox.
#ifndef KEYS_FOLDER
#define KEYS_FOLDER "/media/developer/.omniemu"
#endif

static int is_plain(const char *id) { return *id && strspn(id, "0123456789abcdefABCDEF-") == strlen(id); }

static void file_of(const char *name, char path[128]) { snprintf(path, 128, "%s/%s", KEYS_FOLDER, name); }

static int read_file(const char *name, char *out, size_t size) {
    char path[128];
    file_of(name, path);
    int fd = open(path, O_RDONLY | O_NOFOLLOW);
    if (fd < 0) return -1;
    ssize_t got = read(fd, out, size - 1);
    close(fd);
    out[got > 0 ? got : 0] = 0;
    return got > 0 ? 0 : -1;
}

static int write_file(const char *name, const char *text) {
    char path[128];
    file_of(name, path);
    if (mkdir(KEYS_FOLDER, 0700) != 0 && errno != EEXIST) { perror(KEYS_FOLDER); return -1; }
    int fd = open(path, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW, 0600);
    if (fd < 0) { perror(path); return -1; }
    int is_whole = write(fd, text, strlen(text)) == (ssize_t)strlen(text);
    close(fd);
    return is_whole ? 0 : -1;
}

int keys_get(const char *id, char key[KEY_SIZE]) {
    if (!is_plain(id)) return -1;
    if (read_file(id, key, KEY_SIZE) == 0 && strlen(key) == KEY_SIZE - 1) return 0;
    unsigned char random[(KEY_SIZE - 1) / 2];
    int fd = open("/dev/urandom", O_RDONLY);
    if (fd < 0) return -1;
    int is_read = read(fd, random, sizeof random) == (ssize_t)sizeof random;
    close(fd);
    if (!is_read) return -1;
    for (size_t i = 0; i < sizeof random; i++) snprintf(key + i * 2, 3, "%02x", random[i]);
    write_file(id, key); // without it the Mac asks again the next time
    return 0;
}

void keys_code(const char *key, char code[5]) {
    char start[7];
    snprintf(start, sizeof start, "%.6s", key);
    snprintf(code, 5, "%04lu", strtoul(start, NULL, 16) % 10000);
}

void keys_last_mac(char id[MAC_ID_SIZE]) { if (read_file("last", id, MAC_ID_SIZE) != 0) *id = 0; }
void keys_set_last_mac(const char *id) { write_file("last", id); }
