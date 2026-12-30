#include "library.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

int next_line(char **rest, char **fields, int most) {
    char *line = *rest;
    if (!line || !*line) return -1;
    char *end = strchr(line, '\n');
    *rest = end ? end + 1 : line + strlen(line);
    if (end) *end = 0;
    int count = 0;
    while (line && count < most) {
        fields[count++] = line;
        line = strchr(line, '\t');
        if (line) *line++ = 0;
    }
    return count;
}

static int add_game(shelf *s, const game *g) {
    if (s->count % 32 == 0) {
        game *more = realloc(s->games, sizeof *more * (size_t)(s->count + 32));
        if (!more) return -1;
        s->games = more;
    }
    s->games[s->count++] = *g;
    return 0;
}

library *library_parse(char *text) {
    library *l = calloc(1, sizeof *l);
    char *rest = text, *f[5];
    if (!l || next_line(&rest, f, 5) != 2 || strcmp(f[0], "omniemu") != 0 || strcmp(f[1], "1") != 0) {
        free(l);
        free(text);
        return NULL;
    }
    l->text = text;
    for (int fields; (fields = next_line(&rest, f, 5)) >= 0;) {
        if (fields == 3 && strcmp(f[0], "shelf") == 0) {
            if (l->count == SHELVES_MOST) break;
            l->shelves[l->count++] = (shelf){.is_recent = strcmp(f[1], "recent") == 0, .title = f[2]};
        } else if (fields == 5 && strcmp(f[0], "game") == 0 && l->count) {
            game g = {.is_gun = strchr(f[2], 'g') != NULL, .is_favorite = strchr(f[2], 'f') != NULL, .title = f[3], .year = f[4]};
            snprintf(g.token, sizeof g.token, "%s", f[1]);
            if (add_game(&l->shelves[l->count - 1], &g) != 0) break;
        }
    }
    return l;
}

library *library_only_guns(const library *all) {
    library *l = calloc(1, sizeof *l);
    if (!l) return NULL;
    for (int s = 0; s < all->count; s++) {
        shelf kept = {.is_recent = all->shelves[s].is_recent, .title = all->shelves[s].title};
        for (int i = 0; i < all->shelves[s].count; i++)
            if (all->shelves[s].games[i].is_gun) add_game(&kept, &all->shelves[s].games[i]);
        if (kept.count) l->shelves[l->count++] = kept;
    }
    return l;
}

int library_has_guns(const library *l) {
    for (int s = 0; s < l->count; s++)
        for (int i = 0; i < l->shelves[s].count; i++) if (l->shelves[s].games[i].is_gun) return 1;
    return 0;
}

void library_free(library *l) {
    if (!l) return;
    for (int s = 0; s < l->count; s++) free(l->shelves[s].games);
    free(l->text);
    free(l);
}

void game_page_parse(game_page *page, const char *token, char *text) {
    memset(page, 0, sizeof *page);
    snprintf(page->token, sizeof page->token, "%s", token);
    char *rest = text, *f[3];
    for (int fields; (fields = next_line(&rest, f, 3)) >= 0;) {
        if (fields == 2 && strcmp(f[0], "button") == 0 && page->button_count < PLAY_BUTTONS)
            snprintf(page->buttons[page->button_count++], sizeof page->buttons[0], "%s", f[1]);
        if (fields == 2 && strcmp(f[0], "summary") == 0) snprintf(page->summary, sizeof page->summary, "%s", f[1]);
        if (fields != 3 || strcmp(f[0], "fact") != 0) continue;
        int column = atoi(f[1]);
        if (column < 0 || column >= FACT_COLUMNS || page->fact_count[column] == FACTS_MOST) continue;
        snprintf(page->facts[column][page->fact_count[column]++], sizeof page->facts[0][0], "%s", f[2]);
    }
}

static int find_setting(const game_options *o, const char *id) {
    for (int i = 0; i < o->setting_count; i++) if (strcmp(o->settings[i].id, id) == 0) return i;
    return -1;
}

#define TAKE(to, from) snprintf(to, sizeof to, "%s", from)
void game_options_parse(game_options *o, char *text) {
    memset(o, 0, sizeof *o);
    char *rest = text, *f[5];
    for (int fields; (fields = next_line(&rest, f, 5)) >= 0;) {
        if (fields == 2 && strcmp(f[0], "states") == 0) o->has_states = strcmp(f[1], "usable") == 0;
        else if (fields == 2 && strcmp(f[0], "said") == 0) TAKE(o->said, f[1]);
        else if (fields == 3 && strcmp(f[0], "state") == 0 && o->state_count < STATES_MOST) {
            TAKE(o->states[o->state_count].token, f[1]);
            TAKE(o->states[o->state_count++].title, f[2]);
        } else if (fields == 5 && strcmp(f[0], "gun") == 0 && o->input_count < INPUTS_MOST) {
            o->inputs[o->input_count].slot = atoi(f[1]);
            TAKE(o->inputs[o->input_count].id, f[2]);
            TAKE(o->inputs[o->input_count].name, f[3]);
            TAKE(o->inputs[o->input_count++].buttons, f[4]);
        } else if (fields == 4 && strcmp(f[0], "setting") == 0 && o->setting_count < SETTINGS_MOST) {
            TAKE(o->settings[o->setting_count].id, f[1]);
            TAKE(o->settings[o->setting_count].title, f[2]);
            TAKE(o->settings[o->setting_count++].value, f[3]);
        } else if (fields == 5 && strcmp(f[0], "choice") == 0 && o->choice_count < CHOICES_MOST && find_setting(o, f[1]) >= 0) {
            o->choices[o->choice_count].setting = find_setting(o, f[1]);
            TAKE(o->choices[o->choice_count].token, f[2]);
            TAKE(o->choices[o->choice_count].title, f[3]);
            o->choices[o->choice_count++].is_chosen = strcmp(f[4], "1") == 0;
        }
    }
}
