#define GL_SILENCE_DEPRECATION
#include "gl_target.h"

#include <OpenGL/CGLIOSurface.h>
#include <OpenGL/OpenGL.h>
#include <OpenGL/gl3.h>
#include <dlfcn.h>
#include <stdlib.h>

struct mamer_gl_target {
    CGLContextObj context;
    GLuint framebuffer, color, depth;
    GLuint copy_framebuffer, copy_texture;
    GLuint vertex_array;
    int width, height;
};

mamer_gl_target *mamer_gl_create(unsigned major, unsigned minor) {
    const bool needs_4 = major > 3 || (major == 3 && minor > 2);
    if (major > 4 || (major == 4 && minor > 1)) return NULL;
    CGLPixelFormatAttribute attributes[] = {
        kCGLPFAOpenGLProfile,
        (CGLPixelFormatAttribute)(needs_4 ? kCGLOGLPVersion_GL4_Core : kCGLOGLPVersion_3_2_Core),
        kCGLPFAAccelerated, kCGLPFAColorSize, 24, kCGLPFAAlphaSize, 8, 0,
    };
    CGLPixelFormatObj format = NULL;
    GLint count = 0;
    if (CGLChoosePixelFormat(attributes, &format, &count) != kCGLNoError || format == NULL) return NULL;
    CGLContextObj context = NULL;
    const CGLError error = CGLCreateContext(format, NULL, &context);
    CGLDestroyPixelFormat(format);
    if (error != kCGLNoError) return NULL;

    mamer_gl_target *target = calloc(1, sizeof(*target));
    if (target == NULL) {
        CGLDestroyContext(context);
        return NULL;
    }
    target->context = context;
    CGLSetCurrentContext(context);
    glGenFramebuffers(1, &target->framebuffer);
    glGenFramebuffers(1, &target->copy_framebuffer);
    glGenTextures(1, &target->color);
    glGenTextures(1, &target->copy_texture);
    glGenRenderbuffers(1, &target->depth);
    // A core profile draws nothing without a vertex array, and some cores
    // expect the frontend to have bound one.
    glGenVertexArrays(1, &target->vertex_array);
    glBindVertexArray(target->vertex_array);
    return target;
}

void mamer_gl_destroy(mamer_gl_target *target) {
    if (target == NULL) return;
    CGLSetCurrentContext(target->context);
    glDeleteFramebuffers(1, &target->framebuffer);
    glDeleteFramebuffers(1, &target->copy_framebuffer);
    glDeleteTextures(1, &target->color);
    glDeleteTextures(1, &target->copy_texture);
    glDeleteRenderbuffers(1, &target->depth);
    glDeleteVertexArrays(1, &target->vertex_array);
    CGLSetCurrentContext(NULL);
    CGLDestroyContext(target->context);
    free(target);
}

void mamer_gl_make_current(mamer_gl_target *target) {
    if (CGLGetCurrentContext() != target->context) CGLSetCurrentContext(target->context);
}

bool mamer_gl_resize(mamer_gl_target *target, int width, int height) {
    if (width <= target->width && height <= target->height) return true;
    if (width < target->width) width = target->width;
    if (height < target->height) height = target->height;

    GLint draw, read, texture, renderbuffer, unpack;
    glGetIntegerv(GL_DRAW_FRAMEBUFFER_BINDING, &draw);
    glGetIntegerv(GL_READ_FRAMEBUFFER_BINDING, &read);
    glGetIntegerv(GL_TEXTURE_BINDING_2D, &texture);
    glGetIntegerv(GL_RENDERBUFFER_BINDING, &renderbuffer);
    glGetIntegerv(GL_PIXEL_UNPACK_BUFFER_BINDING, &unpack);

    glBindBuffer(GL_PIXEL_UNPACK_BUFFER, 0);
    glBindTexture(GL_TEXTURE_2D, target->color);
    glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8, width, height, 0, GL_RGBA, GL_UNSIGNED_BYTE, NULL);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_NEAREST);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_NEAREST);
    glBindRenderbuffer(GL_RENDERBUFFER, target->depth);
    glRenderbufferStorage(GL_RENDERBUFFER, GL_DEPTH24_STENCIL8, width, height);
    glBindFramebuffer(GL_FRAMEBUFFER, target->framebuffer);
    glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, target->color, 0);
    glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_DEPTH_STENCIL_ATTACHMENT, GL_RENDERBUFFER, target->depth);
    const bool complete = glCheckFramebufferStatus(GL_FRAMEBUFFER) == GL_FRAMEBUFFER_COMPLETE;

    glBindFramebuffer(GL_DRAW_FRAMEBUFFER, (GLuint)draw);
    glBindFramebuffer(GL_READ_FRAMEBUFFER, (GLuint)read);
    glBindTexture(GL_TEXTURE_2D, (GLuint)texture);
    glBindRenderbuffer(GL_RENDERBUFFER, (GLuint)renderbuffer);
    glBindBuffer(GL_PIXEL_UNPACK_BUFFER, (GLuint)unpack);
    if (complete) {
        target->width = width;
        target->height = height;
    }
    return complete;
}

uintptr_t mamer_gl_framebuffer(const mamer_gl_target *target) { return target->framebuffer; }

bool mamer_gl_copy(mamer_gl_target *target, IOSurfaceRef surface, bool bottom_left_origin) {
    const GLint width = (GLint)IOSurfaceGetWidth(surface), height = (GLint)IOSurfaceGetHeight(surface);
    if (width > target->width || height > target->height) return false;

    GLint draw, read, texture;
    GLboolean mask[4];
    glGetIntegerv(GL_DRAW_FRAMEBUFFER_BINDING, &draw);
    glGetIntegerv(GL_READ_FRAMEBUFFER_BINDING, &read);
    glGetIntegerv(GL_TEXTURE_BINDING_RECTANGLE, &texture);
    glGetBooleanv(GL_COLOR_WRITEMASK, mask);
    const GLboolean scissor = glIsEnabled(GL_SCISSOR_TEST), srgb = glIsEnabled(GL_FRAMEBUFFER_SRGB);

    glBindTexture(GL_TEXTURE_RECTANGLE, target->copy_texture);
    const CGLError error = CGLTexImageIOSurface2D(target->context, GL_TEXTURE_RECTANGLE, GL_RGBA8, width, height,
                                                  GL_BGRA, GL_UNSIGNED_INT_8_8_8_8_REV, surface, 0);
    bool copied = false;
    if (error == kCGLNoError) {
        glBindFramebuffer(GL_READ_FRAMEBUFFER, target->framebuffer);
        glBindFramebuffer(GL_DRAW_FRAMEBUFFER, target->copy_framebuffer);
        glFramebufferTexture2D(GL_DRAW_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_RECTANGLE, target->copy_texture, 0);
        if (glCheckFramebufferStatus(GL_DRAW_FRAMEBUFFER) == GL_FRAMEBUFFER_COMPLETE) {
            glDisable(GL_SCISSOR_TEST);
            glDisable(GL_FRAMEBUFFER_SRGB);
            glColorMask(GL_TRUE, GL_TRUE, GL_TRUE, GL_TRUE);
            glBlitFramebuffer(0, 0, width, height,
                              0, bottom_left_origin ? height : 0, width, bottom_left_origin ? 0 : height,
                              GL_COLOR_BUFFER_BIT, GL_NEAREST);
            copied = true;
        }
    }

    if (scissor) glEnable(GL_SCISSOR_TEST);
    if (srgb) glEnable(GL_FRAMEBUFFER_SRGB);
    glColorMask(mask[0], mask[1], mask[2], mask[3]);
    glBindTexture(GL_TEXTURE_RECTANGLE, (GLuint)texture);
    glBindFramebuffer(GL_DRAW_FRAMEBUFFER, (GLuint)draw);
    glBindFramebuffer(GL_READ_FRAMEBUFFER, (GLuint)read);
    // Hands the copy to the GPU, so Metal sees it.
    glFlush();
    return copied;
}

retro_proc_address_t mamer_gl_proc_address(const char *name) {
    static void *library;
    if (library == NULL) library = dlopen("/System/Library/Frameworks/OpenGL.framework/OpenGL", RTLD_LAZY);
    return library == NULL ? NULL : (retro_proc_address_t)dlsym(library, name);
}
