// How far a box is turned, in degrees, and how it gets there.
#pragma once

typedef struct { float at, wanted, speed; } spring;
int spring_step(spring *s, float seconds); // 1 while it moves

#define TURN_RESTING_YAW 28.0f // shows the spine

typedef struct { spring yaw, pitch; } box_turn;

void turn_to(box_turn *t, float yaw);                    // the shortest way, and upright
void turn_by(box_turn *t, float yaw, float pitch);       // from where it is going
void turn_drag(box_turn *t, float across, float down, float seconds); // held; in points
void turn_let_go(box_turn *t);                           // it goes on a little
int turn_step(box_turn *t, float seconds);               // 1 while it moves
