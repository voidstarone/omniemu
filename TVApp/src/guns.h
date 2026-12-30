// The light guns plugged into the TV, read straight from Linux as our patched RetroArch does
// (webos-lightgun.patch in the webos-lightgun project).
//
// gun_remote.py on the TV wakes the guns and lists them in GUNS_LIST, one "<gun number> <path>
// <id>" per line, only while this app is in front. Then the guns are ours alone; we let go as
// soon as the list disappears. The app has to be in `exclude_apps` and `share_apps` there.
#pragma once
#include <poll.h>
#include "gun.h"

#define GUNS_LIST "/tmp/gun_remote.share"
enum { GUN_SLOTS = 2, GUN_NODES = 12 }; // a gun is a mouse, a keyboard and a joystick

typedef struct {
    gun guns[GUN_SLOTS];
    int is_there[GUN_SLOTS];
    struct { int fd, slot, aims; } nodes[GUN_NODES];
    int count;
    char list[1024];
} guns;

void guns_init(guns *g);
void guns_follow(guns *g); // the list; call it every 50 ms
int guns_watch(const guns *g, struct pollfd *out);
// Reads what came; `changes` has one entry per slot.
void guns_read(guns *g, const struct pollfd *polled, int count, gun_change changes[GUN_SLOTS]);
void guns_close(guns *g);
