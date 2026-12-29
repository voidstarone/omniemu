#ifndef OMNIEMU_CORE_LOG_H
#define OMNIEMU_CORE_LOG_H

#include "libretro.h"

/// The logger handed to cores; writes to stderr. It lives in C because the
/// libretro log callback is variadic, which Swift cannot implement.
void omniemu_core_log_install(struct retro_log_callback *callback);

#endif
