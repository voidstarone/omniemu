// The box of the game whose page is open, side by side from the Mac, fetched on a thread of its own:
// the Mac may have to find the scans on the internet first.
#pragma once
#include "box.h"
#include "link.h"

int boxes_start(mac_link *mac); // 0 on success
void boxes_stop(void);
// Call it for as long as the page is on screen. NULL until the whole box is there, and for games without one.
const box_shape *boxes_get(const char *token, int height);
void boxes_let_go(void);
int boxes_update(void); // once a frame; 1 if one came
