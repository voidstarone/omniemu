#pragma once
#include "sound_buffer.h"

int speaker_open(sound_buffer *sound); // 0 on success; the game also plays without
void speaker_close(void);
