#include "turn.h"
#include <math.h>

#define STIFFNESS 10.5f // as SwiftUI's spring of 0.6 seconds
#define DAMPING 0.88f
#define STEP (1 / 240.0f)
#define MOST_PITCH 55.0f
#define DEGREES_PER_POINT 0.45f
#define GOES_ON 0.15f // seconds

static float upright(float pitch) { return fminf(fmaxf(pitch, -MOST_PITCH), MOST_PITCH); }

int spring_step(spring *s, float seconds) {
    if (s->at == s->wanted && s->speed == 0) return 0;
    for (float left = seconds; left > 0; left -= STEP) {
        float step = fminf(left, STEP);
        s->speed += (STIFFNESS * STIFFNESS * (s->wanted - s->at) - 2 * DAMPING * STIFFNESS * s->speed) * step;
        s->at += s->speed * step;
    }
    if (fabsf(s->wanted - s->at) < 0.001f && fabsf(s->speed) < 0.01f) { s->at = s->wanted; s->speed = 0; }
    return 1;
}

void turn_to(box_turn *t, float yaw) {
    t->yaw.wanted = yaw + roundf((t->yaw.at - yaw) / 360) * 360;
    t->pitch.wanted = 0;
}

void turn_by(box_turn *t, float yaw, float pitch) {
    t->yaw.wanted += yaw;
    t->pitch.wanted = upright(t->pitch.wanted + pitch);
}

static void drag(spring *s, float to, float seconds) {
    // Pointers do not move in every frame.
    if (seconds > 0) s->speed += ((to - s->at) / seconds - s->speed) * 0.4f;
    s->at = s->wanted = to;
}

void turn_drag(box_turn *t, float across, float down, float seconds) {
    drag(&t->yaw, t->yaw.at + across * DEGREES_PER_POINT, seconds);
    drag(&t->pitch, upright(t->pitch.at - down * DEGREES_PER_POINT), seconds);
}

void turn_let_go(box_turn *t) {
    t->yaw.wanted = t->yaw.at + t->yaw.speed * GOES_ON;
    t->pitch.wanted = upright(t->pitch.at + t->pitch.speed * GOES_ON);
}

int turn_step(box_turn *t, float seconds) { return spring_step(&t->yaw, seconds) | spring_step(&t->pitch, seconds); }
