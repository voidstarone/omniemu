// LG's NDL DirectMedia, version 2 (webOS 5 and later). Loaded at run time, never shipped.
#include "decoder.h"
#include <dlfcn.h>
#include <stdatomic.h>
#include <stdio.h>
#include <string.h>

#define NDL_DIRECTMEDIA_API_VERSION 2
#include <NDL_directmedia_v2.h>

static struct {
    int (*Init)(const char *, ResourceReleased);
    int (*Quit)(void);
    int (*Load)(NDL_DIRECTMEDIA_DATA_INFO_T *, NDLMediaLoadCallback);
    int (*Unload)(void);
    int (*Play)(void *, unsigned int, long long);
    int (*SetArea)(int, int, int, int);
    int (*Queued)(int *);
    const char *(*Error)(void);
} ndl;

enum { EVENT_ERROR = 18 };
static atomic_int broken; // set from the library's own thread

static void on_event(int type, long long number, const char *text) {
    fprintf(stderr, "ndl event type=%d number=%lld text=%s\n", type, number, text ? text : "");
    if (type == EVENT_ERROR) atomic_store(&broken, 1);
}
static void on_released(const char *type) {
    fprintf(stderr, "ndl resource released: %s\n", type ? type : "");
}

static int ndl_open(const video_format *format) {
    atomic_store(&broken, 0);
    NDL_DIRECTMEDIA_DATA_INFO_T info;
    memset(&info, 0, sizeof info); // no audio
    info.video.width = (int)format->width;
    info.video.height = (int)format->height;
    info.video.type = format->codec == VIDEO_HEVC ? NDL_VIDEO_TYPE_H265 : NDL_VIDEO_TYPE_H264;
    if (ndl.Load(&info, on_event) != 0) return -1;
    if (ndl.SetArea(0, 0, 1920, 1080) != 0) fprintf(stderr, "set area: %s\n", ndl.Error());
    return 0;
}
static int ndl_submit(const uint8_t *data, uint32_t size, int64_t pts) {
    if (atomic_load(&broken)) return -1;
    return ndl.Play((void *)data, size, pts);
}
static int ndl_queued(void) {
    int length = -1;
    return ndl.Queued(&length) == 0 ? length : -1;
}
static void ndl_close(void) { ndl.Unload(); }
static void ndl_shutdown(void) { ndl.Quit(); }
static const char *ndl_error(void) {
    const char *text = ndl.Error();
    return text ? text : "unknown";
}

const decoder *ndl_decoder(const char *app_id) {
    static const decoder self = {"ndl", ndl_open, ndl_submit, ndl_queued,
                                 ndl_close, ndl_shutdown, ndl_error};
    void *lib = dlopen("libNDL_directmedia.so.1", RTLD_NOW | RTLD_GLOBAL);
    if (!lib) { fprintf(stderr, "%s\n", dlerror()); return NULL; }
#define LOAD(field, symbol) \
    if (!(*(void **)&ndl.field = dlsym(lib, symbol))) { fprintf(stderr, "missing " symbol "\n"); return NULL; }
    LOAD(Init, "NDL_DirectMediaInit")
    LOAD(Quit, "NDL_DirectMediaQuit")
    LOAD(Load, "NDL_DirectMediaLoad")
    LOAD(Unload, "NDL_DirectMediaUnload")
    LOAD(Play, "NDL_DirectVideoPlay")
    LOAD(SetArea, "NDL_DirectVideoSetArea")
    LOAD(Queued, "NDL_DirectVideoGetRenderBufferLength")
    LOAD(Error, "NDL_DirectMediaGetError")
#undef LOAD
    if (ndl.Init(app_id, on_released) != 0) {
        fprintf(stderr, "ndl init: %s\n", ndl_error());
        return NULL;
    }
    return &self;
}
