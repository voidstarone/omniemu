#include "macs.h"
#include <arpa/inet.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <poll.h>
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>
#include "library.h"

enum { MACS_PORT = 48112 };
static const char QUESTION[] = "OmniEmu?";

int macs_add(mac_list *list, char *answer, struct in_addr from) {
    char *f[4];
    if (next_line(&answer, f, 4) != 4 || strcmp(f[0], "OmniEmu!") != 0 || strcmp(f[1], "1") != 0 || !*f[2]) return 0;
    for (int i = 0; i < list->count; i++) if (strcmp(list->all[i].id, f[2]) == 0) return 0;
    if (list->count == MACS_MOST) return 0;
    mac *m = &list->all[list->count++];
    snprintf(m->id, sizeof m->id, "%s", f[2]);
    snprintf(m->name, sizeof m->name, "%s", f[3]);
    m->address = from;
    return 1;
}

static void ask(int s) {
    struct ifaddrs *all, *i;
    if (getifaddrs(&all) != 0) return;
    for (i = all; i; i = i->ifa_next) {
        if (!i->ifa_addr || i->ifa_addr->sa_family != AF_INET || !(i->ifa_flags & IFF_BROADCAST) || !i->ifa_broadaddr) continue;
        struct sockaddr_in to = *(struct sockaddr_in *)(void *)i->ifa_broadaddr;
        to.sin_port = htons(MACS_PORT);
        sendto(s, QUESTION, sizeof QUESTION - 1, 0, (struct sockaddr *)&to, sizeof to);
    }
    freeifaddrs(all);
}

static int64_t now_ms(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec * 1000LL + t.tv_nsec / 1000000;
}

int macs_find(mac_list *list, int wait_ms) {
    memset(list, 0, sizeof *list);
    int s = socket(AF_INET, SOCK_DGRAM, 0), yes = 1;
    if (s < 0) return -1;
    setsockopt(s, SOL_SOCKET, SO_BROADCAST, &yes, sizeof yes);
    int64_t start = now_ms();
    int asked = 0;
    for (int64_t passed; (passed = now_ms() - start) < wait_ms;) {
        if (passed >= asked * wait_ms / 3) { ask(s); asked++; } // three times, as Wi-Fi loses some
        struct pollfd p = {.fd = s, .events = POLLIN};
        if (poll(&p, 1, 50) <= 0) continue;
        char answer[256];
        struct sockaddr_in from;
        socklen_t length = sizeof from;
        ssize_t size = recvfrom(s, answer, sizeof answer - 1, 0, (struct sockaddr *)&from, &length);
        if (size <= 0) continue;
        answer[size] = 0;
        macs_add(list, answer, from.sin_addr);
    }
    close(s);
    return list->count;
}
