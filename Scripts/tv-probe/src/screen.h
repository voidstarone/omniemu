// The transparent interface layer above the video, and the remote's buttons.
#pragma once

typedef enum { KEY_NONE, KEY_QUIT, KEY_PRESS, KEY_NEXT, KEY_PREVIOUS, KEY_TIMESTAMPS } screen_key;

int screen_open(void); // 0 on success
screen_key screen_poll(void);
// Draws the reference square, a bar that lights as soon as OK is pressed, the test number as a row of dots, and the settings mark.
void screen_draw(int flash_on, int pressed, int test_number, int timestamps_on, int failed);
void screen_close(void);
