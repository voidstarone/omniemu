#include "view.h"
#include <math.h>
#include <stdio.h>
#include <string.h>
#include "box_paint.h"
#include "boxes.h"
#include "paint.h"
#include "pictures.h"

#define STILL_MARGIN 14.0f // around a box in its picture, for the shadow
#define SMALL_COVER 52.0f  // on a card
#define PAGE_MARGIN 32.0f
#define COLUMN_WIDTH (POINTS_WIDE * 0.36f)
#define DETAILS_X (PAGE_MARGIN + COLUMN_WIDTH + 36)
#define DETAILS_WIDTH (POINTS_WIDE - DETAILS_X - PAGE_MARGIN)
#define DETAILS_Y (POINTS_HIGH * 0.34f)
#define BACKDROP_HEIGHT (POINTS_HIGH * 0.68f)
#define PLAIN_ASPECT 0.7f
#define GROWTH 1.05f // of what is chosen

static const color BACKGROUND = {23, 23, 23, 255}, WHITE = {255, 255, 255, 255}, QUIET = {255, 255, 255, 140},
                   FAINT = {255, 255, 255, 80}, HAIRLINE = {255, 255, 255, 18}, STAR = {255, 214, 10, 255},
                   PLACEHOLDER = {41, 41, 41, 255}, BUTTON = {255, 255, 255, 36}, BLACK = {0, 0, 0, 255};

static color fade(color c, float by) { c.a = (Uint8)((float)c.a * by); return c; }
static area grow(area a, float by) { return (area){a.x - a.w * (by - 1) / 2, a.y - a.h * (by - 1) / 2, a.w * by, a.h * by}; }
static area around(area a, float by) { return (area){a.x - by, a.y - by, a.w + 2 * by, a.h + 2 * by}; }
static float between(float a, float b, float at) { return a + (b - a) * at; }

static picture cover_picture(const char *token, int height) {
    char path[96];
    snprintf(path, sizeof path, "/cover/%s?height=%d&scale=%.2f", token, height, (double)PIXELS_PER_POINT);
    return pictures_get(path);
}

static float aspect_of(picture p) {
    if (!p.texture) return PLAIN_ASPECT;
    return ((float)p.w / PIXELS_PER_POINT - 2 * STILL_MARGIN) / ((float)p.h / PIXELS_PER_POINT - 2 * STILL_MARGIN);
}

// `height` is the one the picture was asked for in.
static void draw_cover(picture p, int height, area box, float alpha) {
    if (p.texture) paint_picture(p.texture, around(box, STILL_MARGIN * box.h / (float)height), (Uint8)(alpha * 255));
    else paint_round(box, 4, fade(PLACEHOLDER, alpha));
}

void view_background(void) { paint_clear(BACKGROUND); }
void view_game(void) { paint_clear((color){0, 0, 0, 0}); }
void view_silence(void) {
    view_game();
    paint_box((area){0, 0, POINTS_WIDE, 7}, (color){255, 170, 0, 255});
}

static void draw_bar(const browser *b) {
    static const char *const names[BAR_BUTTONS] = {"All Games", "Light Gun Games", "Here", "On the Mac"};
    area top = browser_bar_button(b, 0);
    if (top.y + top.h < 0) return;
    paint_text("OmniEmu", SHELF_MARGIN, top.y + 2, 0, 22, BOLD, WHITE);
    for (int i = 0; i < BAR_BUTTONS; i += 2) {
        area first = browser_bar_button(b, i), last = browser_bar_button(b, i + 1);
        if (browser_has_button(b, i)) paint_round((area){first.x, first.y, last.x + last.w - first.x, first.h}, 17, (color){255, 255, 255, 20});
    }
    if (browser_has_button(b, BAR_PADS_HERE)) {
        area here = browser_bar_button(b, BAR_PADS_HERE);
        paint_text_centred("Controllers", (area){here.x - 96, here.y, 92, here.h}, 13, SEMIBOLD, QUIET);
    }
    for (int i = 0; i < BAR_BUTTONS; i++) {
        if (!browser_has_button(b, i)) continue;
        area a = browser_bar_button(b, i);
        int is_chosen = b->row == ROW_BAR && b->bar_button == i;
        if (is_chosen || i == b->bar.games || i == b->bar.pads) paint_round(a, 17, is_chosen ? WHITE : (color){255, 255, 255, 60});
        paint_text_centred(names[i], a, 13, SEMIBOLD, is_chosen ? BLACK : WHITE);
    }
}

static void draw_tile(browser *b, int row, int column, const char *hidden) {
    const shelf *s = &b->games->shelves[row];
    const game *g = &s->games[column];
    int is_chosen = row == b->row && column == b->shelves[row].column;
    area a = browser_tile(b, row, column), box = is_chosen ? grow(a, GROWTH) : a;
    int is_hidden = hidden && strcmp(hidden, g->token) == 0;
    if (s->is_recent) {
        char path[96];
        snprintf(path, sizeof path, "/card/%s?scale=%.2f", g->token, (double)PIXELS_PER_POINT);
        picture p = pictures_get(path);
        if (is_chosen) paint_round(around(box, 3), 15, WHITE);
        if (p.texture) paint_picture(p.texture, box, 255);
        else paint_round(box, 12, PLACEHOLDER);
        return;
    }
    picture p = cover_picture(g->token, (int)COVER_HEIGHT);
    if (p.texture) browser_set_width(b, row, column, a.h * aspect_of(p));
    if (is_hidden) return;
    if (is_chosen) paint_round(around(box, 3), 6, WHITE);
    draw_cover(p, (int)COVER_HEIGHT, box, 1);
    if (!p.texture) paint_text_centred(g->title, around(box, -8), 12, SEMIBOLD, QUIET);
    float y = a.y + a.h + 11, star = g->is_favorite ? 14 : 0;
    float width = paint_text(g->title, a.x, y, a.w - star, 13, SEMIBOLD, is_chosen ? WHITE : (color){255, 255, 255, 215});
    if (star) paint_text("\xE2\x98\x85", a.x + width + 4, y, 0, 11, REGULAR, STAR);
    paint_text(g->year, a.x, y + 17, 0, 12, REGULAR, QUIET);
}

void view_shelves(browser *b, const char *hidden) {
    if (browser_has_bar(b)) draw_bar(b);
    for (int row = 0; row < b->games->count; row++) {
        const shelf *s = &b->games->shelves[row];
        area title = browser_title(b, row);
        // The next shelf is loaded before it comes into view.
        if (title.y > POINTS_HIGH + 100 || title.y + 330 < 0) continue;
        float width = paint_text(s->title, title.x, title.y, 0, 18, BOLD, WHITE);
        char count[16];
        snprintf(count, sizeof count, "%d", s->count);
        paint_text(count, title.x + width + 7, title.y + 5, 0, 12.5f, REGULAR, FAINT);
        paint_box((area){title.x, title.y + 28, title.w, 0.6f}, HAIRLINE);
        for (int pass = 0; pass < 2; pass++) // the chosen one on top
            for (int i = 0; i < s->count; i++) {
                int is_chosen = row == b->row && i == b->shelves[row].column;
                area a = browser_tile(b, row, i);
                if (is_chosen == pass && a.x < POINTS_WIDE + 160 && a.x + a.w > -160) draw_tile(b, row, i, hidden);
            }
    }
}

// MARK: - A game's page

static area mix(area a, area b, float at) {
    return (area){between(a.x, b.x, at), between(a.y, b.y, at), between(a.w, b.w, at), between(a.h, b.h, at)};
}

static area cover_zoomed(float aspect) {
    float width = fminf(POINTS_WIDE * 0.88f, POINTS_HIGH * 0.88f * aspect), height = width / aspect;
    return (area){(POINTS_WIDE - width) / 2, (POINTS_HIGH - height) / 2, width, height};
}

static area cover_on_page(float aspect) {
    float width = fminf(COLUMN_WIDTH, (POINTS_HIGH - 2 * PAGE_MARGIN) * aspect);
    return (area){PAGE_MARGIN, PAGE_MARGIN, width, width / aspect};
}

area view_cover_on(const browser *b) {
    area a = browser_tile(b, b->row, b->shelves[b->row].column);
    if (!b->games->shelves[b->row].is_recent) return a;
    return (area){a.x + 12, a.y + a.h - 12 - SMALL_COVER, SMALL_COVER * PLAIN_ASPECT, SMALL_COVER};
}

void view_zoom(page_view *p, int is_zoomed) {
    p->is_zoomed = is_zoomed;
    p->zoom.wanted = (float)is_zoomed;
    // A box turned by hand is enlarged as it is.
    if (!is_zoomed) turn_to(&p->turn, TURN_RESTING_YAW);
}

// Straight on, as on the shelf, until the whole box is there and again on the way back.
static int step_box(page_view *p, float seconds) {
    int has_box = p->is_open && boxes_get(p->token, (int)cover_on_page(PLAIN_ASPECT).h) != NULL;
    if (has_box && !p->has_box) turn_to(&p->turn, TURN_RESTING_YAW);
    if (p->was_open && !p->is_open) {
        view_zoom(p, 0);
        turn_to(&p->turn, 0);
    }
    p->has_box = has_box;
    p->was_open = p->is_open;
    return turn_step(&p->turn, seconds) | spring_step(&p->zoom, seconds);
}

int view_step(page_view *p, float seconds) {
    float wanted = p->is_open ? 1 : 0, before = p->shown, scrolled = p->scroll;
    p->shown += (wanted - p->shown) * (1 - expf(-seconds * 12));
    if (fabsf(wanted - p->shown) < 0.004f) p->shown = wanted;
    p->wanted_scroll = fminf(fmaxf(p->wanted_scroll, 0), p->scroll_most);
    p->scroll += (p->wanted_scroll - p->scroll) * (1 - expf(-seconds * 12));
    if (fabsf(p->wanted_scroll - p->scroll) < 0.3f) p->scroll = p->wanted_scroll;
    if (p->shown <= 0 && !p->is_open) { boxes_let_go(); return p->shown != before; }
    return step_box(p, seconds) || p->shown != before || p->scroll != scrolled;
}

static area play_button(const page_view *p, int i) { return (area){DETAILS_X + (float)i * 238, DETAILS_Y + 50 - p->scroll, 230, 36}; }
int view_play_buttons(const page_view *p) { return p->details && p->details->button_count ? p->details->button_count : 1; }
int view_play_button_at(const page_view *p, float x, float y) {
    for (int i = 0; i < view_play_buttons(p); i++) if (area_has(play_button(p, i), x, y)) return i;
    return -1;
}

static void draw_details(page_view *p) {
    float y = DETAILS_Y - p->scroll;
    paint_text(p->title, DETAILS_X, y, DETAILS_WIDTH, 30, BOLD, fade(WHITE, p->shown));
    for (int i = 0; i < view_play_buttons(p); i++) {
        int is_chosen = i == p->chosen;
        const char *name = p->details && p->details->button_count ? p->details->buttons[i] : "Play";
        paint_round(play_button(p, i), 18, fade(is_chosen ? WHITE : (color){255, 255, 255, 60}, p->shown));
        paint_text_centred(name, play_button(p, i), 15, SEMIBOLD, fade(is_chosen ? BLACK : WHITE, p->shown));
    }
    area button = play_button(p, 0);
    y = button.y + button.h + 22;
    if (!p->details) return;
    int most = 0, place = 0;
    for (int c = 0; c < FACT_COLUMNS; c++) {
        if (!p->details->fact_count[c]) continue;
        float x = DETAILS_X + (float)place++ * (DETAILS_WIDTH + 24) / 2;
        for (int i = 0; i < p->details->fact_count[c]; i++)
            paint_text(p->details->facts[c][i], x, y + (float)i * 19, (DETAILS_WIDTH - 24) / 2, 13.5f, SEMIBOLD, fade(WHITE, p->shown));
        if (p->details->fact_count[c] > most) most = p->details->fact_count[c];
    }
    y += (float)most * 19 + 16;
    if (p->details->summary[0])
        y += paint_paragraph(p->details->summary, DETAILS_X, y, DETAILS_WIDTH, 14, fade((color){255, 255, 255, 217}, p->shown));
    p->scroll_most = fmaxf(y + p->scroll + PAGE_MARGIN - POINTS_HIGH, 0);
}

static void draw_box(const page_view *p, const box_shape *shape) {
    box_quad quads[BOX_QUADS];
    int count = box_quads(shape, p->cover, p->turn.yaw.at, p->turn.pitch.at, quads);
    area under = box_bounds(quads, count);
    under.y += 8;
    paint_shadow(under, 18, (Uint8)(p->shown * 153));
    box_paint(quads, count, shape->shade);
}

static void draw_cover_hint(const page_view *p) {
    float alpha = p->shown * fminf(fmaxf(1 - p->zoom.at, 0), 1);
    if (p->chosen != COVER_CHOSEN || alpha <= 0) return;
    area a = {p->cover.x + (p->cover.w - 150) / 2, p->cover.y + p->cover.h - 44, 150, 32};
    paint_shadow(a, 8, (Uint8)(alpha * 150));
    paint_round(a, 16, fade(WHITE, alpha));
    paint_text_centred("Enlarge Cover", a, 13.5f, SEMIBOLD, fade(BLACK, alpha));
}

void view_page(page_view *p) {
    if (p->shown <= 0) return;
    paint_box((area){0, 0, POINTS_WIDE, POINTS_HIGH}, fade(BACKGROUND, p->shown));
    char path[96];
    snprintf(path, sizeof path, "/backdrop/%s?width=%d&height=%d&scale=1.25", p->token, (int)POINTS_WIDE, (int)BACKDROP_HEIGHT);
    picture back = pictures_get(path);
    if (back.texture) paint_picture(back.texture, (area){0, 0, POINTS_WIDE, BACKDROP_HEIGHT}, (Uint8)(p->shown * 255));
    draw_details(p);

    picture small = cover_picture(p->token, (int)COVER_HEIGHT);
    area to = cover_on_page(aspect_of(small)), from = p->from;
    from.w = from.h * aspect_of(small);
    p->cover = mix(mix(from, to, p->shown), cover_zoomed(aspect_of(small)), p->zoom.at);
    if (p->zoom.at > 0) paint_box((area){0, 0, POINTS_WIDE, POINTS_HIGH}, fade((color){0, 0, 0, 190}, fminf(p->zoom.at, 1)));
    // Kept while it flies back, though no longer asked for.
    const box_shape *box = boxes_get(p->token, (int)to.h);
    if (box) { draw_box(p, box); draw_cover_hint(p); return; }
    int height = (int)to.h;
    picture large = small.texture ? cover_picture(p->token, height) : small;
    if (large.texture && small.texture) draw_cover(large, height, p->cover, 1);
    else draw_cover(small, (int)COVER_HEIGHT, p->cover, 1);
    draw_cover_hint(p);
}

// MARK: - Questions

#define DIALOG_WIDTH 560.0f
#define DIALOG_BUTTON 40.0f

static int is_short(const dialog *d) { return strlen(d->text) < 60; }
static float text_height(const dialog *d) { return !d->text ? 0 : is_short(d) ? 34 : 74; }
static area dialog_area(const dialog *d) {
    float buttons = d->is_list ? (float)d->count * (DIALOG_BUTTON + 8) : d->count ? DIALOG_BUTTON + 8 : 0;
    float height = 28 + 34 + text_height(d) + (d->count ? 14 : 0) + buttons + 20;
    return (area){(POINTS_WIDE - DIALOG_WIDTH) / 2, (POINTS_HIGH - height) / 2, DIALOG_WIDTH, height};
}

static area dialog_button(const dialog *d, int i) {
    area in = dialog_area(d);
    float top = in.y + 28 + 34 + text_height(d) + 14;
    if (d->is_list) return (area){in.x + 28, top + (float)i * (DIALOG_BUTTON + 8), in.w - 56, DIALOG_BUTTON};
    float width = (in.w - 56 - (float)(d->count - 1) * 12) / (float)d->count;
    return (area){in.x + 28 + (float)i * (width + 12), top, width, DIALOG_BUTTON};
}

void view_dialog(const dialog *d) {
    area in = dialog_area(d);
    paint_box((area){0, 0, POINTS_WIDE, POINTS_HIGH}, (color){0, 0, 0, 150});
    paint_round(in, 18, (color){46, 46, 48, 255});
    paint_text_centred(d->title, (area){in.x + 28, in.y + 24, in.w - 56, 34}, 21, BOLD, WHITE);
    if (d->text && is_short(d)) paint_text_centred(d->text, (area){in.x + 28, in.y + 64, in.w - 56, 26}, 15, REGULAR, (color){255, 255, 255, 190});
    else if (d->text) paint_paragraph(d->text, in.x + 32, in.y + 70, in.w - 64, 15, (color){255, 255, 255, 190});
    for (int i = 0; i < d->count; i++) {
        area a = dialog_button(d, i);
        paint_round(a, 12, i == d->chosen ? WHITE : BUTTON);
        paint_text_centred(d->buttons[i], around(a, -8), 15, SEMIBOLD, i == d->chosen ? BLACK : WHITE);
    }
}

int view_dialog_at(const dialog *d, float x, float y) {
    for (int i = 0; i < d->count; i++) if (area_has(dialog_button(d, i), x, y)) return i;
    return -1;
}

void view_guns(const gun_view guns[GUN_SLOTS]) {
    // As the guns themselves: player 1's is pink, player 2's blue.
    static const color colors[GUN_SLOTS] = {{255, 84, 170, 255}, {64, 156, 255, 255}};
    for (int i = 0; i < GUN_SLOTS; i++) {
        if (!guns[i].is_there || !guns[i].is_aimed) continue;
        float x = guns[i].x * POINTS_WIDE, y = guns[i].y * POINTS_HIGH;
        paint_round((area){x - 9, y - 9, 18, 18}, 9, (color){255, 255, 255, 230});
        paint_round((area){x - 7, y - 7, 14, 14}, 7, colors[i]);
        paint_round((area){x - 2, y - 2, 4, 4}, 2, WHITE);
    }
}
