#include "core_log.h"

#include <stdarg.h>
#include <stdio.h>

static void core_log(enum retro_log_level level, const char *format, ...) {
    // Debug chatter can run to several lines per frame.
    if (level == RETRO_LOG_DEBUG || format == NULL) return;
    va_list arguments;
    va_start(arguments, format);
    vfprintf(stderr, format, arguments);
    va_end(arguments);
}

void omniemu_core_log_install(struct retro_log_callback *callback) {
    callback->log = core_log;
}
