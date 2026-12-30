#include "game_menu.h"
#include <stdio.h>
#include <string.h>

enum { ROWS = 6 }; // of a list, besides More and Back
typedef enum { RESUME, SAVE, STATES, STATE, LOAD, SETTINGS, SETTING, CHOICE, BUTTONS, INPUT, USUAL, MORE, MAIN, EXIT_GAME } action;

// MARK: - What is on screen

static void start(game_menu *m, const char *title, const char *text, int is_list) {
    int chosen = m->dialog.chosen;
    m->dialog = (dialog){.title = title, .text = text, .is_list = is_list, .chosen = chosen};
}

static void add(game_menu *m, action what, int which, const char *label) {
    int i = m->dialog.count;
    if (i == DIALOG_BUTTONS) return;
    snprintf(m->labels[i], sizeof m->labels[i], "%s", label);
    m->dialog.buttons[i] = m->labels[i];
    m->does[i].what = what;
    m->does[i].which = which;
    m->dialog.count++;
}

static int has_inputs(const game_options *o, int slot) {
    for (int i = 0; i < o->input_count; i++) if (o->inputs[i].slot == slot) return 1;
    return 0;
}

static void draw_main(game_menu *m, const input *in, const game_options *o) {
    int guns = 0;
    for (int i = 0; o && i < GUN_SLOTS; i++) guns += in->gun[i].is_there && has_inputs(o, i + 1);
    start(m, m->title, o && !o->has_states ? "This game cannot save states." : NULL, o != NULL);
    add(m, RESUME, 0, "Resume");
    if (o && o->has_states) {
        add(m, SAVE, 0, "Save State");
        if (o->state_count) add(m, STATES, 0, "Load State\xE2\x80\xA6");
    }
    if (o && o->setting_count) add(m, SETTINGS, 0, "Settings\xE2\x80\xA6");
    for (int i = 0; guns && i < GUN_SLOTS; i++) {
        if (!in->gun[i].is_there || !has_inputs(o, i + 1)) continue;
        char label[64];
        snprintf(label, sizeof label, guns > 1 ? "Gun %d Buttons\xE2\x80\xA6" : "Gun Buttons\xE2\x80\xA6", i + 1);
        add(m, BUTTONS, i + 1, label);
    }
    add(m, EXIT_GAME, 0, "Exit Game");
}

static void add_list_end(game_menu *m, int count) {
    if (count > ROWS) add(m, MORE, 0, "More\xE2\x80\xA6");
    add(m, MAIN, 0, "Back");
}

static void draw_states(game_menu *m, const game_options *o) {
    start(m, "Load State", NULL, 1);
    if (m->page * ROWS >= o->state_count) m->page = 0;
    for (int i = m->page * ROWS; i < o->state_count && i < (m->page + 1) * ROWS; i++) add(m, STATE, i, o->states[i].title);
    add_list_end(m, o->state_count);
}

static void draw_settings(game_menu *m, const game_options *o) {
    start(m, "Settings", NULL, 1);
    if (m->page * ROWS >= o->setting_count) m->page = 0;
    for (int i = m->page * ROWS; i < o->setting_count && i < (m->page + 1) * ROWS; i++) {
        char label[160];
        snprintf(label, sizeof label, "%s:  %s", o->settings[i].title, o->settings[i].value);
        add(m, SETTING, i, label);
    }
    add_list_end(m, o->setting_count);
}

static int count_choices(const game_options *o, int setting) {
    int count = 0;
    for (int i = 0; i < o->choice_count; i++) count += o->choices[i].setting == setting;
    return count;
}

static void draw_choices(game_menu *m, const game_options *o) {
    int count = count_choices(o, m->setting);
    start(m, o->settings[m->setting].title, NULL, 1);
    if (m->page * ROWS >= count) m->page = 0;
    for (int i = 0, row = 0; i < o->choice_count; i++) {
        if (o->choices[i].setting != m->setting || row++ / ROWS != m->page) continue;
        char label[128];
        snprintf(label, sizeof label, o->choices[i].is_chosen ? "\xE2\x80\xA2  %s" : "%s", o->choices[i].title);
        add(m, CHOICE, i, label);
    }
    add_list_end(m, count);
}

static void draw_buttons(game_menu *m, const game_options *o) {
    start(m, "Gun Buttons", "Choose what to change.", 1);
    int count = 0;
    for (int i = 0; i < o->input_count; i++) count += o->inputs[i].slot == m->slot;
    if (m->page * ROWS >= count) m->page = 0;
    for (int i = 0, row = 0; i < o->input_count; i++) {
        if (o->inputs[i].slot != m->slot || row++ / ROWS != m->page) continue;
        char label[128];
        snprintf(label, sizeof label, "%s:  %s", o->inputs[i].name, o->inputs[i].buttons);
        add(m, INPUT, i, label);
    }
    add_list_end(m, count);
}

static void draw(game_menu *m, const input *in, const game_options *o) {
    if (!o && m->screen != MENU_WAITS && m->screen != MENU_SAYS) m->screen = MENU_MAIN;
    // A pad that went may have taken its player along.
    if (m->screen == MENU_CHOICES && m->setting >= o->setting_count) m->screen = MENU_SETTINGS;
    switch (m->screen) {
    case MENU_MAIN: draw_main(m, in, o); break;
    case MENU_STATES: draw_states(m, o); break;
    case MENU_ASKS_TO_LOAD:
        start(m, "Load This State?", "What you played since then is lost.", 0);
        add(m, LOAD, m->state, "Load");
        add(m, STATES, 0, "Cancel");
        break;
    case MENU_SETTINGS: draw_settings(m, o); break;
    case MENU_CHOICES: draw_choices(m, o); break;
    case MENU_BUTTONS: draw_buttons(m, o); break;
    case MENU_TAKES_BUTTON:
        snprintf(m->text, sizeof m->text, "Press a button on gun %d. Or use the remote.", m->slot);
        start(m, o->inputs[m->input].name, m->text, 0);
        add(m, USUAL, m->input, "Usual Button");
        add(m, BUTTONS, m->slot, "Cancel");
        break;
    case MENU_WAITS: start(m, "One Moment\xE2\x80\xA6", NULL, 0); break;
    case MENU_SAYS:
        start(m, m->text, NULL, 0);
        add(m, MAIN, 0, "OK");
        break;
    }
    if (m->dialog.chosen >= m->dialog.count) m->dialog.chosen = 0;
}

static void go_to(game_menu *m, menu_screen screen) {
    m->screen = screen;
    m->page = m->dialog.chosen = 0;
}

// MARK: - What the user does

static void ask(game_menu *m, int number, int posts, const char *path) {
    snprintf(m->wish, sizeof m->wish, "%s", path);
    m->wish_posts = posts;
    m->asked_at = number;
}

static void open_menu(game_menu *m, const char *title, int number) {
    memset(m, 0, sizeof *m);
    snprintf(m->title, sizeof m->title, "%s", title[0] ? title : "Paused");
    m->is_open = 1;
    ask(m, number, 0, "/menu");
}

void game_menu_close(game_menu *m) { m->is_open = 0; }

static void set_button(game_menu *m, const game_options *o, int number, int button) {
    char path[128];
    int length = snprintf(path, sizeof path, "/menu/gun/%d/%s", m->slot, o->inputs[m->input].id);
    if (button >= 0) snprintf(path + length, sizeof path - (size_t)length, "?button=%d", button);
    ask(m, number, 1, path);
    m->screen = MENU_BUTTONS;
    m->dialog.chosen = 0;
}

// Starts at what is chosen now.
static void open_choices(game_menu *m, const game_options *o, int setting) {
    go_to(m, MENU_CHOICES);
    m->setting = setting;
    for (int i = 0, row = 0; i < o->choice_count; i++) {
        if (o->choices[i].setting != setting) continue;
        if (o->choices[i].is_chosen) { m->page = row / ROWS; m->dialog.chosen = row % ROWS; }
        row++;
    }
}

static menu_choice press(game_menu *m, const game_options *o, int number) {
    int what = m->does[m->dialog.chosen].what, which = m->does[m->dialog.chosen].which;
    char path[128];
    switch ((action)what) {
    case RESUME: game_menu_close(m); break;
    case SAVE: ask(m, number, 1, "/menu/save"); go_to(m, MENU_WAITS); break;
    case STATES: go_to(m, MENU_STATES); break;
    case STATE: m->state = which; go_to(m, MENU_ASKS_TO_LOAD); break;
    case LOAD:
        snprintf(path, sizeof path, "/menu/load/%s", o->states[which].token);
        ask(m, number, 1, path);
        m->closes_after = 1;
        go_to(m, MENU_WAITS);
        break;
    case SETTINGS: go_to(m, MENU_SETTINGS); break;
    case SETTING: open_choices(m, o, which); break;
    case CHOICE: // the choices stay, to try another
        snprintf(path, sizeof path, "/menu/set/%s/%s", o->settings[m->setting].id, o->choices[which].token);
        ask(m, number, 1, path);
        break;
    case BUTTONS: m->slot = which; go_to(m, MENU_BUTTONS); break;
    case INPUT: m->input = which; m->is_let_go = 0; go_to(m, MENU_TAKES_BUTTON); break;
    case USUAL: set_button(m, o, number, -1); break;
    case MORE: m->page++; m->dialog.chosen = 0; break;
    case MAIN: go_to(m, MENU_MAIN); break;
    case EXIT_GAME: game_menu_close(m); return MENU_EXITS_GAME;
    }
    return MENU_NOTHING;
}

static void go_back(game_menu *m) {
    switch (m->screen) {
    case MENU_MAIN: game_menu_close(m); break;
    case MENU_ASKS_TO_LOAD: go_to(m, MENU_STATES); break;
    case MENU_TAKES_BUTTON: go_to(m, MENU_BUTTONS); break;
    case MENU_CHOICES: go_to(m, MENU_SETTINGS); break;
    case MENU_STATES: case MENU_SETTINGS: case MENU_BUTTONS: case MENU_WAITS: case MENU_SAYS: go_to(m, MENU_MAIN); break;
    }
}

// The guns only show the button here; everything else is up to the remote.
static menu_choice take_button(game_menu *m, const input *in, const game_options *o, int number) {
    const gun_view *g = &in->gun[m->slot - 1];
    if (in->remote_back) { go_back(m); return MENU_NOTHING; }
    if (in->remote_across) m->dialog.chosen = in->remote_across > 0;
    if (in->remote_ok) return press(m, o, number);
    if (!g->held && !g->pressed) m->is_let_go = 1;
    else if (m->is_let_go && g->pressed) {
        int button = 0;
        while (!(g->pressed >> button & 1)) button++;
        set_button(m, o, number, button);
    }
    return MENU_NOTHING;
}

static void take_answer(game_menu *m, const game_options *o) {
    if (m->screen != MENU_WAITS) return;
    if (o && m->closes_after) { game_menu_close(m); return; }
    m->closes_after = 0;
    snprintf(m->text, sizeof m->text, "%s", o && o->said[0] ? o->said : "That Did Not Work");
    go_to(m, MENU_SAYS);
}

static menu_choice step(game_menu *m, const input *in, menu_answer answer) {
    int is_answered = answer.number != m->asked_at;
    // Until the first answer, what is known is about an earlier game.
    const game_options *o = is_answered || m->screen != MENU_MAIN ? answer.options : NULL;
    if (is_answered) take_answer(m, o);
    if (!m->is_open) return MENU_NOTHING;
    if (in->menu) { game_menu_close(m); return MENU_NOTHING; }
    // Drawn before, so that a choice is made from what was seen.
    if (!m->dialog.count) draw(m, in, o);
    if (m->screen == MENU_TAKES_BUTTON && o) return take_button(m, in, o, answer.number);
    if (in->back) { go_back(m); return MENU_NOTHING; }
    if (!m->dialog.count) return MENU_NOTHING;
    int chosen = m->dialog.chosen + (m->dialog.is_list ? in->down : in->across);
    if (chosen >= 0 && chosen < m->dialog.count) m->dialog.chosen = chosen;
    int under = in->has_pointer ? view_dialog_at(&m->dialog, in->x, in->y) : -1;
    if (under >= 0) m->dialog.chosen = under;
    return in->ok || (in->clicked && under >= 0) ? press(m, o, answer.number) : MENU_NOTHING;
}

menu_choice game_menu_step(game_menu *m, const input *in, const char *title, menu_answer answer) {
    if (!m->is_open) {
        if (!in->menu && !in->remote_back) return MENU_NOTHING;
        open_menu(m, title, answer.number);
        draw(m, in, NULL);
        return MENU_NOTHING;
    }
    int was_count = m->dialog.count, was_last = was_count && m->dialog.chosen == was_count - 1 && m->screen == MENU_MAIN;
    menu_choice choice = step(m, in, answer);
    if (!m->is_open) return choice;
    draw(m, in, answer.number != m->asked_at || m->screen != MENU_MAIN ? answer.options : NULL);
    // More buttons came between: Exit Game stays chosen, not what took its place.
    if (was_last && m->screen == MENU_MAIN && m->dialog.count > was_count) m->dialog.chosen = m->dialog.count - 1;
    return choice;
}
