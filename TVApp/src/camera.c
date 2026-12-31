#include "camera.h"
#include <errno.h>
#include <fcntl.h>
#include <linux/videodev2.h>
#include <poll.h>
#include <stdio.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>

enum { NODES = 64, BUFFERS = 4, WIDTH = 640, HEIGHT = 480, FRAMES_PER_SECOND = 30, LOOK_EVERY_MS = 2000, TIMEOUT_MS = 100, SILENT_AFTER_MS = 3000 };

typedef struct {
    int fd, count;
    struct { void *start; size_t size; } buffers[BUFFERS];
} webcam;

static int call(int fd, unsigned long request, void *argument) {
    int result;
    do result = ioctl(fd, request, argument); while (result < 0 && errno == EINTR);
    return result;
}

// The TV has video nodes of its own, which are better left alone: only the kernel's list tells which ones are webcams.
static int is_webcam(int node) {
    char path[96], text[256];
    snprintf(path, sizeof path, "/sys/class/video4linux/video%d/device/uevent", node);
    int fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return 0;
    ssize_t length = read(fd, text, sizeof text - 1);
    close(fd);
    text[length > 0 ? length : 0] = 0;
    return strstr(text, "DRIVER=uvcvideo") != NULL;
}

static int has_webcam(void) {
    for (int i = 0; i < NODES; i++) if (is_webcam(i)) return 1;
    return 0;
}

static void webcam_close(webcam *w) {
    int type = V4L2_BUF_TYPE_VIDEO_CAPTURE;
    call(w->fd, VIDIOC_STREAMOFF, &type);
    for (int i = 0; i < w->count; i++) munmap(w->buffers[i].start, w->buffers[i].size);
    close(w->fd);
    w->fd = -1;
}

static int webcam_run(webcam *w) {
    struct v4l2_format format = {.type = V4L2_BUF_TYPE_VIDEO_CAPTURE};
    format.fmt.pix.width = WIDTH;
    format.fmt.pix.height = HEIGHT;
    format.fmt.pix.pixelformat = V4L2_PIX_FMT_MJPEG;
    // Every webcam made for a TV has it; the node beside the picture's fails here.
    if (call(w->fd, VIDIOC_S_FMT, &format) < 0 || format.fmt.pix.pixelformat != V4L2_PIX_FMT_MJPEG) return -1;
    struct v4l2_streamparm rate = {.type = V4L2_BUF_TYPE_VIDEO_CAPTURE};
    rate.parm.capture.timeperframe = (struct v4l2_fract){1, FRAMES_PER_SECOND};
    call(w->fd, VIDIOC_S_PARM, &rate); // any other rate does, too

    struct v4l2_requestbuffers request = {.count = BUFFERS, .type = V4L2_BUF_TYPE_VIDEO_CAPTURE, .memory = V4L2_MEMORY_MMAP};
    if (call(w->fd, VIDIOC_REQBUFS, &request) < 0) return -1;
    for (uint32_t i = 0; i < request.count && i < BUFFERS; i++) {
        struct v4l2_buffer b = {.index = i, .type = V4L2_BUF_TYPE_VIDEO_CAPTURE, .memory = V4L2_MEMORY_MMAP};
        if (call(w->fd, VIDIOC_QUERYBUF, &b) < 0) return -1;
        void *start = mmap(NULL, b.length, PROT_READ | PROT_WRITE, MAP_SHARED, w->fd, b.m.offset);
        if (start == MAP_FAILED) return -1;
        w->buffers[w->count].start = start;
        w->buffers[w->count++].size = b.length;
        if (call(w->fd, VIDIOC_QBUF, &b) < 0) return -1;
    }
    int type = V4L2_BUF_TYPE_VIDEO_CAPTURE;
    return w->count ? call(w->fd, VIDIOC_STREAMON, &type) : -1;
}

static int webcam_open(webcam *w) {
    for (int i = 0; i < NODES; i++) {
        if (!is_webcam(i)) continue;
        char path[32];
        snprintf(path, sizeof path, "/dev/video%d", i);
        memset(w, 0, sizeof *w);
        w->fd = open(path, O_RDWR | O_NONBLOCK | O_CLOEXEC);
        if (w->fd >= 0 && webcam_run(w) == 0) { fprintf(stderr, "camera: %s\n", path); return 0; }
        fprintf(stderr, "camera: %s: %s\n", path, strerror(errno));
        if (w->fd >= 0) webcam_close(w);
    }
    return -1;
}

// Returns -1 when it is gone, 0 when nothing came yet.
static int webcam_read(webcam *w, camera *c) {
    struct pollfd p = {.fd = w->fd, .events = POLLIN};
    if (poll(&p, 1, TIMEOUT_MS) <= 0) return 0;
    struct v4l2_buffer b = {.type = V4L2_BUF_TYPE_VIDEO_CAPTURE, .memory = V4L2_MEMORY_MMAP};
    if (call(w->fd, VIDIOC_DQBUF, &b) < 0) return errno == EAGAIN ? 0 : -1;
    int is_good = !(b.flags & V4L2_BUF_FLAG_ERROR) && b.index < (uint32_t)w->count && b.bytesused > 0 && b.bytesused <= CAMERA_IMAGE_SIZE;
    if (is_good) {
        pthread_mutex_lock(&c->lock);
        memcpy(c->image, w->buffers[b.index].start, b.bytesused);
        c->size = b.bytesused;
        pthread_mutex_unlock(&c->lock);
    }
    return call(w->fd, VIDIOC_QBUF, &b) < 0 ? -1 : is_good;
}

static int64_t now_ms(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec * 1000LL + t.tv_nsec / 1000000;
}

static int is_wanted(camera *c) {
    pthread_mutex_lock(&c->lock);
    int wanted = c->runs && c->is_wanted;
    pthread_mutex_unlock(&c->lock);
    return wanted;
}

static void show(camera *c) {
    webcam w;
    if (webcam_open(&w) != 0) return;
    int64_t last = now_ms();
    while (is_wanted(c)) {
        int result = webcam_read(&w, c);
        if (result > 0) last = now_ms();
        if (result < 0 || now_ms() - last > SILENT_AFTER_MS) break;
    }
    webcam_close(&w);
    fprintf(stderr, "camera: off\n");
}

static void *run(void *argument) {
    camera *c = argument;
    pthread_mutex_lock(&c->lock);
    while (c->runs) {
        pthread_mutex_unlock(&c->lock);
        int is_there = has_webcam();
        pthread_mutex_lock(&c->lock);
        c->is_there = is_there;
        if (c->runs && c->is_wanted && is_there) {
            pthread_mutex_unlock(&c->lock);
            show(c);
            pthread_mutex_lock(&c->lock);
        }
        if (!c->runs) break;
        // Also after a failure, which might repeat itself at once.
        struct timespec until;
        clock_gettime(CLOCK_REALTIME, &until);
        until.tv_sec += LOOK_EVERY_MS / 1000;
        pthread_cond_timedwait(&c->wake, &c->lock, &until);
    }
    pthread_mutex_unlock(&c->lock);
    return NULL;
}

int camera_start(camera *c) {
    memset(c, 0, sizeof *c);
    pthread_mutex_init(&c->lock, NULL);
    pthread_cond_init(&c->wake, NULL);
    c->runs = 1;
    if (pthread_create(&c->thread, NULL, run, c) == 0) return 0;
    c->runs = 0;
    return -1;
}

void camera_stop(camera *c) {
    if (!c->runs) return;
    pthread_mutex_lock(&c->lock);
    c->runs = 0;
    pthread_cond_signal(&c->wake);
    pthread_mutex_unlock(&c->lock);
    pthread_join(c->thread, NULL);
}

void camera_want(camera *c, int wanted) {
    pthread_mutex_lock(&c->lock);
    if (wanted && !c->is_wanted) pthread_cond_signal(&c->wake);
    if (!wanted) c->size = 0;
    c->is_wanted = wanted;
    pthread_mutex_unlock(&c->lock);
}

int camera_is_there(camera *c) {
    pthread_mutex_lock(&c->lock);
    int is_there = c->is_there;
    pthread_mutex_unlock(&c->lock);
    return is_there;
}

size_t camera_take(camera *c, uint8_t *out) {
    pthread_mutex_lock(&c->lock);
    size_t size = c->size;
    if (size) memcpy(out, c->image, size);
    c->size = 0;
    pthread_mutex_unlock(&c->lock);
    return size;
}
