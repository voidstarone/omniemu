// The Macs on the network that run OmniEmu and let TVs in.
#pragma once
#include <netinet/in.h>

enum { MACS_MOST = 8, MAC_ID_SIZE = 40, MAC_NAME_SIZE = 64 };

typedef struct {
    char id[MAC_ID_SIZE], name[MAC_NAME_SIZE];
    struct in_addr address;
} mac;

typedef struct { mac all[MACS_MOST]; int count; } mac_list;

// What a Mac answers; one that answers from two addresses counts once. Returns 1 if it is new.
int macs_add(mac_list *list, char *answer, struct in_addr from);
// Asks everyone and waits for the answers. Returns how many there are, or -1.
int macs_find(mac_list *list, int wait_ms);
