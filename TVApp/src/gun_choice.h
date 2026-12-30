// Whether to show only light gun games: asked when a gun turns up.
#pragma once
#include <stdint.h>

typedef struct {
    int asks;      // the question is on screen
    int only_guns;
    int is_there;  // guns, as last thought
    int64_t gone_since;
} gun_choice;

void gun_choice_update(gun_choice *c, int guns, int has_gun_games, int64_t now_ms);
void gun_choice_answer(gun_choice *c, int only_guns); // also without being asked
