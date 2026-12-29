#ifndef OMNIEMU_GL_TARGET_H
#define OMNIEMU_GL_TARGET_H

#include <IOSurface/IOSurface.h>
#include <stdbool.h>
#include <stdint.h>

#include "libretro.h"

// An offscreen OpenGL context and the framebuffer a core draws in. In C
// because every OpenGL call is deprecated on macOS, which C can silence.
// Use it from one thread, with the context current.
typedef struct omniemu_gl_target omniemu_gl_target;

// Null when this Mac cannot give a core profile context of that version.
omniemu_gl_target *omniemu_gl_create(unsigned major, unsigned minor);
void omniemu_gl_destroy(omniemu_gl_target *target);
void omniemu_gl_make_current(omniemu_gl_target *target);

// Makes the framebuffer at least this large. Its name never changes.
bool omniemu_gl_resize(omniemu_gl_target *target, int width, int height);
uintptr_t omniemu_gl_framebuffer(const omniemu_gl_target *target);

// Copies the picture in the framebuffer's corner to `surface`, top row
// first, leaving the core's OpenGL state as it was.
bool omniemu_gl_copy(omniemu_gl_target *target, IOSurfaceRef surface, bool bottom_left_origin);

retro_proc_address_t omniemu_gl_proc_address(const char *name);

#endif
