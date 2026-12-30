#include "box_paint.h"
#include <math.h>
#include <stdio.h>
#include <string.h>
#define SDL_USE_BUILTIN_OPENGL_DEFINITIONS
#include <SDL2/SDL_opengles2.h>

#define GL_FUNCTIONS(X) \
    X(void, ActiveTexture, (GLenum)) X(void, AttachShader, (GLuint, GLuint)) X(void, BindAttribLocation, (GLuint, GLuint, const GLchar *)) \
    X(void, BindBuffer, (GLenum, GLuint)) X(void, BindTexture, (GLenum, GLuint)) X(void, BlendFuncSeparate, (GLenum, GLenum, GLenum, GLenum)) \
    X(void, CompileShader, (GLuint)) X(GLuint, CreateProgram, (void)) X(GLuint, CreateShader, (GLenum)) \
    X(void, DeleteTextures, (GLsizei, const GLuint *)) X(void, Disable, (GLenum)) X(void, DisableVertexAttribArray, (GLuint)) \
    X(void, DrawArrays, (GLenum, GLint, GLsizei)) X(void, Enable, (GLenum)) X(void, EnableVertexAttribArray, (GLuint)) \
    X(void, GenTextures, (GLsizei, GLuint *)) X(GLenum, GetError, (void)) X(void, GetIntegerv, (GLenum, GLint *)) \
    X(void, GetProgramInfoLog, (GLuint, GLsizei, GLsizei *, GLchar *)) X(void, GetProgramiv, (GLuint, GLenum, GLint *)) \
    X(GLint, GetUniformLocation, (GLuint, const GLchar *)) X(GLboolean, IsEnabled, (GLenum)) X(void, LinkProgram, (GLuint)) \
    X(void, PixelStorei, (GLenum, GLint)) X(void, ShaderSource, (GLuint, GLsizei, const GLchar *const *, const GLint *)) \
    X(void, TexImage2D, (GLenum, GLint, GLint, GLsizei, GLsizei, GLint, GLenum, GLenum, const void *)) \
    X(void, TexParameteri, (GLenum, GLenum, GLint)) X(void, Uniform1f, (GLint, GLfloat)) X(void, Uniform3fv, (GLint, GLsizei, const GLfloat *)) \
    X(void, UseProgram, (GLuint)) X(void, VertexAttribPointer, (GLuint, GLint, GLenum, GLboolean, GLsizei, const void *)) \
    X(void, Viewport, (GLint, GLint, GLsizei, GLsizei))

#define FIELD(result, name, arguments) result (GL_APIENTRY *name) arguments;
static struct { GL_FUNCTIONS(FIELD) } gl;

// Not those SDL uses.
enum { AT_PLACE = 4, AT_PICTURE = 5 };
enum { WIDE = 1920, HIGH = 1080 };
#ifndef GL_UNPACK_ROW_LENGTH
#define GL_UNPACK_ROW_LENGTH 0x0CF2 // from version 3 on
#endif

static const char VERTEX[] =
    "attribute vec4 place; attribute vec2 picture; varying vec2 at;\n"
    "void main() { at = picture; gl_Position = place; }\n";
// `edges` are lines whose distance is positive inside. Only the outline is softened, or gaps would show between the sides.
static const char FRAGMENT[] =
    "#ifdef GL_ES\nprecision highp float;\n#endif\n"
    "varying vec2 at; uniform sampler2D side; uniform float light; uniform vec3 edges[4];\n"
    "float inside(vec3 edge) { return clamp(dot(edge, vec3(gl_FragCoord.xy, 1.0)), 0.0, 1.0); }\n"
    "void main() {\n"
    "  vec4 c = texture2D(side, at);\n"
    "  float cover = inside(edges[0]) * inside(edges[1]) * inside(edges[2]) * inside(edges[3]);\n"
    "  gl_FragColor = vec4(c.rgb * light, c.a) * cover;\n"
    "}\n";

static SDL_Renderer *renderer;
static GLuint program, textures[BOX_SIDES];
static GLint light_at, edges_at;

static GLuint shader(GLenum kind, const char *source) {
    GLuint s = gl.CreateShader(kind);
    gl.ShaderSource(s, 1, &source, NULL);
    gl.CompileShader(s);
    return s;
}

int box_paint_start(SDL_Renderer *r) {
#define LOAD(result, name, arguments) \
    if (!(*(void **)&gl.name = sdl.GL_GetProcAddress("gl" #name))) { fprintf(stderr, "no gl" #name ", boxes stay flat\n"); return -1; }
    GL_FUNCTIONS(LOAD)
    GLuint p = gl.CreateProgram();
    gl.AttachShader(p, shader(GL_VERTEX_SHADER, VERTEX));
    gl.AttachShader(p, shader(GL_FRAGMENT_SHADER, FRAGMENT));
    gl.BindAttribLocation(p, AT_PLACE, "place");
    gl.BindAttribLocation(p, AT_PICTURE, "picture");
    gl.LinkProgram(p);
    GLint is_linked = 0;
    gl.GetProgramiv(p, GL_LINK_STATUS, &is_linked);
    if (!is_linked) {
        char text[512] = "";
        gl.GetProgramInfoLog(p, sizeof text, NULL, text);
        fprintf(stderr, "boxes stay flat: %s\n", text);
        return -1;
    }
    light_at = gl.GetUniformLocation(p, "light");
    edges_at = gl.GetUniformLocation(p, "edges");
    renderer = r;
    program = p;
    return 0;
}

// The first texture unit's, which SDL uses.
static GLint bound_texture(void) {
    GLint bound;
    gl.ActiveTexture(GL_TEXTURE0);
    gl.GetIntegerv(GL_TEXTURE_BINDING_2D, &bound);
    return bound;
}

void box_paint_unload(void) {
    if (!textures[BOX_FRONT]) return;
    sdl.RenderFlush(renderer);
    gl.DeleteTextures(BOX_SIDES, textures); // skips those that are 0
    memset(textures, 0, sizeof textures);
}

int box_paint_load(SDL_Surface *const sides[BOX_SIDES]) {
    if (!program) return -1;
    box_paint_unload();
    sdl.RenderFlush(renderer);
    GLint before = bound_texture(), alignment = 4, row_length = 0;
    gl.GetIntegerv(GL_UNPACK_ALIGNMENT, &alignment);
    gl.GetIntegerv(GL_UNPACK_ROW_LENGTH, &row_length);
    gl.PixelStorei(GL_UNPACK_ALIGNMENT, 4);
    gl.PixelStorei(GL_UNPACK_ROW_LENGTH, 0);
    for (int i = 0; i < BOX_SIDES; i++) {
        if (!sides[i]) continue;
        gl.GenTextures(1, &textures[i]);
        gl.BindTexture(GL_TEXTURE_2D, textures[i]);
        // Without these a size that is no power of two is not allowed.
        gl.TexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
        gl.TexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
        gl.TexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
        gl.TexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
        gl.TexImage2D(GL_TEXTURE_2D, 0, GL_RGBA, sides[i]->w, sides[i]->h, 0, GL_RGBA, GL_UNSIGNED_BYTE, sides[i]->pixels);
    }
    gl.PixelStorei(GL_UNPACK_ALIGNMENT, alignment);
    gl.PixelStorei(GL_UNPACK_ROW_LENGTH, row_length);
    gl.BindTexture(GL_TEXTURE_2D, (GLuint)before);
    while (gl.GetError() != GL_NO_ERROR) {} // version 2 does not know the row's length
    return 0;
}

// In pixels from the bottom left, as fragments are.
static void on_screen(const box_point *p, float out[2]) {
    out[0] = p->x / p->w * PIXELS_PER_POINT;
    out[1] = HIGH - p->y / p->w * PIXELS_PER_POINT;
}

static void set_edges(const box_quad *q) {
    static const int ends[4][2] = {{0, 1}, {1, 3}, {3, 2}, {2, 0}}; // clockwise from the top
    GLfloat edges[4][3];
    for (int e = 0; e < 4; e++) {
        float a[2], b[2];
        on_screen(&q->corners[ends[e][0]], a);
        on_screen(&q->corners[ends[e][1]], b);
        float across = b[0] - a[0], up = b[1] - a[1], length = sqrtf(across * across + up * up);
        edges[e][0] = edges[e][1] = 0;
        edges[e][2] = 1;
        if (!(q->outline >> e & 1) || length < 0.01f) continue;
        edges[e][0] = up / length;
        edges[e][1] = -across / length;
        edges[e][2] = -(a[0] * edges[e][0] + a[1] * edges[e][1]) + 0.5f;
    }
    gl.Uniform3fv(edges_at, 4, &edges[0][0]);
}

static void draw(const box_quad *q, float shade) {
    static const GLfloat picture[4][2] = {{0, 0}, {1, 0}, {0, 1}, {1, 1}};
    GLfloat place[4][4];
    for (int i = 0; i < 4; i++) {
        const box_point *p = &q->corners[i];
        place[i][0] = p->x * PIXELS_PER_POINT * 2 / WIDE - p->w;
        place[i][1] = p->w - p->y * PIXELS_PER_POINT * 2 / HIGH;
        place[i][2] = 0;
        place[i][3] = p->w;
    }
    gl.BindTexture(GL_TEXTURE_2D, textures[q->side]);
    gl.Uniform1f(light_at, 1 - (1 - q->brightness) * shade);
    set_edges(q);
    gl.VertexAttribPointer(AT_PLACE, 4, GL_FLOAT, GL_FALSE, 0, place);
    gl.VertexAttribPointer(AT_PICTURE, 2, GL_FLOAT, GL_FALSE, 0, picture);
    gl.DrawArrays(GL_TRIANGLE_STRIP, 0, 4);
}

void box_paint(const box_quad *quads, int count, float shade) {
    if (!textures[BOX_FRONT]) return;
    sdl.RenderFlush(renderer);
    GLint used, buffer, viewport[4], blend[4], texture = bound_texture();
    gl.GetIntegerv(GL_CURRENT_PROGRAM, &used);
    gl.GetIntegerv(GL_ARRAY_BUFFER_BINDING, &buffer);
    gl.GetIntegerv(GL_VIEWPORT, viewport);
    gl.GetIntegerv(GL_BLEND_SRC_RGB, &blend[0]);
    gl.GetIntegerv(GL_BLEND_DST_RGB, &blend[1]);
    gl.GetIntegerv(GL_BLEND_SRC_ALPHA, &blend[2]);
    gl.GetIntegerv(GL_BLEND_DST_ALPHA, &blend[3]);
    GLboolean blends = gl.IsEnabled(GL_BLEND);

    gl.UseProgram(program);
    gl.BindBuffer(GL_ARRAY_BUFFER, 0);
    gl.Viewport(0, 0, WIDE, HIGH);
    gl.Enable(GL_BLEND);
    gl.BlendFuncSeparate(GL_ONE, GL_ONE_MINUS_SRC_ALPHA, GL_ONE, GL_ONE_MINUS_SRC_ALPHA);
    gl.EnableVertexAttribArray(AT_PLACE);
    gl.EnableVertexAttribArray(AT_PICTURE);
    for (int i = 0; i < count; i++) if (textures[quads[i].side]) draw(&quads[i], shade);
    gl.DisableVertexAttribArray(AT_PLACE);
    gl.DisableVertexAttribArray(AT_PICTURE);

    if (!blends) gl.Disable(GL_BLEND);
    gl.BlendFuncSeparate((GLenum)blend[0], (GLenum)blend[1], (GLenum)blend[2], (GLenum)blend[3]);
    gl.Viewport(viewport[0], viewport[1], viewport[2], viewport[3]);
    gl.BindBuffer(GL_ARRAY_BUFFER, (GLuint)buffer);
    gl.UseProgram((GLuint)used);
    gl.BindTexture(GL_TEXTURE_2D, (GLuint)texture);
}
