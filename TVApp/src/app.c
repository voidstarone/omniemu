#include "app.h"
#include <math.h>
#include <stdio.h>
#include <string.h>
#include "pictures.h"

enum { POINTER_STAYS_MS = 3000, HINT_AFTER_MS = 6000, NOTHING_COMES_AFTER_MS = 25000 };
#define PAGE_STEP 70.0f
#define CLICK_WAY 6.0f // in points: a hand does not click quite still
#define TURN_STEP 30.0f // degrees

void app_start(app *a, mac_link *mac, pad_link *pads) {
    memset(a, 0, sizeof *a);
    a->mac = mac;
    a->pads = pads;
}

void app_end(app *a) {
    browser_free(&a->shelves);
    library_free(a->guns_only);
    library_free(a->all);
}

static bar_state bar_of(const app *a) {
    bar_state bar = {library_has_guns(a->all) ? (a->guns.only_guns ? BAR_GUN_GAMES : BAR_ALL_GAMES) : -1, -1};
    if (a->pad_place != PADS_UNKNOWN) bar.pads = a->pad_place == PADS_ON_TV ? BAR_PADS_HERE : BAR_PADS_ON_MAC;
    return bar;
}

static void show_games(app *a) {
    library *old = a->guns_only;
    a->guns_only = a->guns.only_guns ? library_only_guns(a->all) : NULL;
    browser_show(&a->shelves, a->guns_only ? a->guns_only : a->all, bar_of(a));
    library_free(old);
}

// Returns 1 if they went elsewhere.
static int follow_pads(app *a) {
    pad_place place = pad_link_place(a->pads);
    if (place == a->pad_place) return 0;
    a->pad_place = place;
    if (a->all) browser_set_bar(&a->shelves, bar_of(a));
    return 1;
}

static void take_library(app *a) {
    library *fresh = link_take_library(a->mac);
    if (!fresh) return;
    library *old = a->all;
    a->all = fresh;
    pictures_renew(); // covers may have changed with it
    show_games(a);
    library_free(old);
}

// MARK: - What the user is told and asked

static void say(app *a, app_dialog what, const char *title, const char *text) {
    int is_same = a->shows == what, chosen = a->dialog.chosen;
    a->shows = what;
    a->dialog = (dialog){.title = title, .text = text};
    if (is_same) a->dialog.chosen = chosen;
}

static void add_button(app *a, const char *name) { a->dialog.buttons[a->dialog.count++] = name; }

static void ask_mac(app *a) {
    int is_new = a->shows != ASKS_MAC;
    say(a, ASKS_MAC, "Choose a Mac", NULL);
    a->dialog.is_list = 1;
    for (int i = 0; i < a->news.macs.count; i++) {
        add_button(a, a->news.macs.all[i].name);
        if (is_new && strcmp(a->news.macs.all[i].id, a->news.last_mac) == 0) a->dialog.chosen = i;
    }
    add_button(a, "Search Again");
}

static void choose_dialog(app *a, uint32_t now) {
    if (a->news.state != LINK_SEARCHING) a->searching_since = now;
    switch (a->news.state) {
    case LINK_SEARCHING:
        say(a, SAYS_WAIT, "Looking for OmniEmu\xE2\x80\xA6", now - a->searching_since < HINT_AFTER_MS ? NULL
            : "Open OmniEmu on your Mac and turn on Library > Show Library on TV. The Mac and the TV have to be on the same network.");
        return;
    case LINK_CHOOSING: ask_mac(a); return;
    case LINK_ASKING:
        if (!a->news.code[0]) { say(a, SAYS_WAIT, "Connecting\xE2\x80\xA6", NULL); return; }
        snprintf(a->text, sizeof a->text, "Click Allow in OmniEmu on \xE2\x80\x9C%s\xE2\x80\x9D, if it shows the code %s.", a->news.current.name, a->news.code);
        say(a, SAYS_WAIT, "Allow This TV", a->text);
        return;
    case LINK_REFUSED:
        snprintf(a->text, sizeof a->text, "This TV was not allowed on \xE2\x80\x9C%s\xE2\x80\x9D. To be asked again, quit OmniEmu there and open it again.", a->news.current.name);
        say(a, SAYS_REFUSED, "Not Allowed", a->text);
        add_button(a, "Search Again");
        return;
    case LINK_READY: break;
    }
    if (a->is_failed) {
        say(a, SAYS_FAILED, "The Game Did Not Start", a->text);
        add_button(a, "OK");
    } else if (a->is_billed) {
        say(a, SAYS_SPENT, "Game Over", a->text);
        add_button(a, "OK");
    } else if (a->is_starting) {
        if (a->news.play == PLAY_COPYING) {
            snprintf(a->text, sizeof a->text, "Copying the game to the Mac: %d%%", a->news.percent);
            say(a, SAYS_STARTING, a->page.title, a->text);
        } else say(a, SAYS_STARTING, a->page.title, "Starting\xE2\x80\xA6");
    } else if (a->guns.asks) {
        say(a, ASKS_GUNS, "Light Gun Connected", "Show only light gun games?");
        add_button(a, "Only Light Gun Games");
        add_button(a, "All Games");
    } else {
        a->shows = ASKS_NOTHING;
        a->dialog.chosen = 0;
    }
}

static void press_button(app *a) {
    int button = a->dialog.chosen;
    switch (a->shows) {
    case ASKS_MAC:
        if (button < a->news.macs.count) link_choose(a->mac, button);
        else link_search_again(a->mac);
        break;
    case SAYS_REFUSED: link_search_again(a->mac); break;
    case ASKS_GUNS:
        gun_choice_answer(&a->guns, button == 0);
        if (a->all) show_games(a);
        break;
    case SAYS_FAILED: a->is_failed = 0; break;
    case SAYS_SPENT: a->is_billed = 0; break;
    case ASKS_NOTHING: case SAYS_WAIT: case SAYS_STARTING: break;
    }
}

static void step_dialog(app *a, const input *in) {
    if (in->back) {
        switch (a->shows) {
        case ASKS_MAC: case SAYS_WAIT: case SAYS_REFUSED: a->leaves = 1; break;
        case ASKS_GUNS: a->dialog.chosen = 1; press_button(a); break;
        case SAYS_STARTING: a->is_starting = 0; break; // should it come, it is shown all the same
        case SAYS_FAILED: a->is_failed = 0; break;
        case SAYS_SPENT: a->is_billed = 0; break;
        case ASKS_NOTHING: break;
        }
        return;
    }
    if (!a->dialog.count) return;
    int step = a->dialog.is_list ? in->down : in->across;
    int chosen = a->dialog.chosen + step;
    if (chosen >= 0 && chosen < a->dialog.count) a->dialog.chosen = chosen;
    int under = in->has_pointer ? view_dialog_at(&a->dialog, in->x, in->y) : -1;
    if (under >= 0) a->dialog.chosen = under;
    if (in->ok || (in->clicked && under >= 0)) press_button(a);
}

// MARK: - The shelves and a page

static void open_page(app *a) {
    const game *g = browser_chosen(&a->shelves);
    if (!g) return;
    a->page = (page_view){.is_open = 1, .from = view_cover_on(&a->shelves)};
    a->holds_cover = 0;
    snprintf(a->page.token, sizeof a->page.token, "%s", g->token);
    snprintf(a->page.title, sizeof a->page.title, "%s", g->title);
    link_ask_page(a->mac, g->token);
}

static void press_chosen(app *a) {
    if (a->shelves.row != ROW_BAR) { open_page(a); return; }
    switch ((bar_button)a->shelves.bar_button) {
    case BAR_ALL_GAMES: case BAR_GUN_GAMES:
        gun_choice_answer(&a->guns, a->shelves.bar_button == BAR_GUN_GAMES);
        show_games(a);
        break;
    case BAR_PADS_HERE: link_move_pads(a->mac, pad_place_word(PADS_ON_TV)); break;
    case BAR_PADS_ON_MAC: link_move_pads(a->mac, pad_place_word(PADS_ON_MAC)); break;
    case BAR_BUTTONS: break;
    }
}

static void go_back(app *a) {
    if (a->news.macs.count > 1) link_search_again(a->mac);
    else a->leaves = 1;
}

int app_is_at_home(const app *a) {
    switch (a->shows) {
    case ASKS_NOTHING: return !a->page.is_open && a->news.macs.count <= 1;
    case ASKS_MAC: case SAYS_WAIT: case SAYS_REFUSED: return 1;
    case ASKS_GUNS: case SAYS_STARTING: case SAYS_FAILED: case SAYS_SPENT: return 0;
    }
    return 0;
}

static void step_shelves(app *a, const input *in, uint32_t now, float seconds) {
    if (in->across || in->down) { browser_move(&a->shelves, in->across, in->down); a->pointer_until = now; }
    if (in->roll != 0) browser_roll(&a->shelves, in->roll);
    if ((int32_t)(a->pointer_until - now) > 0) browser_point(&a->shelves, a->x, a->y, seconds);
    int row, column;
    if (in->back) go_back(a);
    else if (in->ok || (in->clicked && browser_at(&a->shelves, in->x, in->y, &row, &column))) press_chosen(a);
}

static void play(app *a, uint32_t now) {
    a->is_starting = 1;
    a->was_played = a->is_billed = 0;
    a->started_at = now;
    a->news.play = PLAY_STARTING;
    link_play(a->mac, a->page.token, a->page.chosen + 1);
}

// Turns the cover while it is held. Returns 1 if the pointer was meant for it.
static int step_held_cover(app *a, const input *in, float seconds) {
    page_view *p = &a->page;
    if (in->clicked && area_has(p->cover, in->x, in->y)) { a->holds_cover = 1; a->held_way = 0; }
    if (!a->holds_cover) return 0;
    a->held_way += fabsf(in->drag_x) + fabsf(in->drag_y);
    if (p->has_box) turn_drag(&p->turn, in->drag_x, in->drag_y, seconds);
    if (!in->let_go) return 1;
    a->holds_cover = 0;
    turn_let_go(&p->turn);
    if (a->held_way < CLICK_WAY) view_zoom(p, !p->is_zoomed);
    return 1;
}

static void step_zoomed(app *a, const input *in) {
    if (in->back || in->ok || in->clicked) view_zoom(&a->page, 0);
    else if (a->page.has_box) turn_by(&a->page.turn, (float)in->across * TURN_STEP, (float)-in->down * TURN_STEP / 2);
}

static void step_page(app *a, const input *in, uint32_t now, float seconds) {
    if (step_held_cover(a, in, seconds)) return;
    if (a->page.is_zoomed) { step_zoomed(a, in); return; }
    if (in->back) { a->page.is_open = 0; return; }
    a->page.wanted_scroll += (float)in->down * PAGE_STEP - in->roll * PAGE_STEP;
    int chosen = a->page.chosen + in->across;
    if (chosen >= COVER_CHOSEN && chosen < view_play_buttons(&a->page)) a->page.chosen = chosen;
    int under = in->has_pointer ? view_play_button_at(&a->page, in->x, in->y) : -1;
    if (under >= 0) a->page.chosen = under;
    if (in->ok && a->page.chosen == COVER_CHOSEN) view_zoom(&a->page, 1);
    else if (in->ok || (in->clicked && under >= 0)) play(a, now);
}

static void watch_start(app *a, uint32_t now) {
    if (!a->is_starting) return;
    if (a->news.play == PLAY_FAILED) app_game_failed(a, a->news.reason);
    // Copying takes as long as it takes.
    else if (a->news.play == PLAY_COPYING) a->started_at = now;
    else if (a->news.play == PLAY_IDLE && now - a->started_at > 5000) app_game_failed(a, "It ended right away.");
    else if (now - a->started_at > NOTHING_COMES_AFTER_MS)
        app_game_failed(a, "It runs on the Mac, but nothing arrives here. Allow OmniEmu on the Mac in System Settings > Privacy & Security > Local Network.");
}

// The Mac keeps telling the last game's cost, which is shown once.
static void watch_end(app *a) {
    if (!a->was_played || a->news.play != PLAY_SPENT) return;
    a->was_played = 0;
    a->is_billed = 1;
    snprintf(a->text, sizeof a->text, "%s", a->news.reason);
}

int app_step(app *a, const input *in, uint32_t now, float seconds) {
    link_news before = a->news;
    link_get(a->mac, &a->news);
    int changes = memcmp(&before, &a->news, sizeof before) != 0;
    changes |= follow_pads(a);
    take_library(a);
    if (a->all) {
        int was_only = a->guns.only_guns;
        gun_choice_update(&a->guns, in->guns, library_has_guns(a->all), now);
        if (was_only && !a->guns.only_guns) show_games(a);
    }
    watch_start(a, now);
    watch_end(a);
    if (in->has_pointer) { a->x = in->x; a->y = in->y; a->pointer_until = now + POINTER_STAYS_MS; }
    a->details = a->news.page;
    a->page.details = strcmp(a->details.token, a->page.token) == 0 ? &a->details : NULL;

    app_dialog showed = a->shows;
    const char *said = a->dialog.text;
    choose_dialog(a, now);
    if (a->shows != ASKS_NOTHING) step_dialog(a, in);
    else if (a->page.is_open) step_page(a, in, now, seconds);
    else if (a->all) step_shelves(a, in, now, seconds);
    choose_dialog(a, now); // as answered

    int moves = view_step(&a->page, seconds);
    if (a->all) moves |= browser_step(&a->shelves, seconds);
    return moves || changes || showed != a->shows || said != a->dialog.text;
}

void app_draw(app *a) {
    view_background();
    if (a->all) {
        if (a->page.shown < 1) view_shelves(&a->shelves, a->page.shown > 0 ? a->page.token : NULL);
        view_page(&a->page);
    }
    if (a->shows != ASKS_NOTHING) view_dialog(&a->dialog);
}

void app_game_began(app *a) {
    a->is_starting = a->is_failed = a->is_billed = 0;
    a->was_played = 1;
}

void app_game_failed(app *a, const char *reason) {
    a->is_starting = 0;
    a->is_failed = 1;
    snprintf(a->text, sizeof a->text, "%s", reason);
}
