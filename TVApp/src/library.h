// What the Mac tells about its games: lines with tabs between their fields.
#pragma once

enum { TOKEN_SIZE = 17, SHELVES_MOST = 64 };

typedef struct {
    char token[TOKEN_SIZE];
    int is_gun, is_favorite;
    const char *title, *year;
} game;

typedef struct {
    int is_recent; // wide cards instead of covers
    const char *title;
    game *games;
    int count;
} shelf;

typedef struct {
    shelf shelves[SHELVES_MOST];
    int count;
    char *text; // what the strings point into; NULL when they are another library's
} library;

library *library_parse(char *text); // takes `text`; NULL if it makes no sense
// The same without the other games. Keep `all` as long as it.
library *library_only_guns(const library *all);
int library_has_guns(const library *l);
void library_free(library *l);

// A game's page.
enum { PLAY_BUTTONS = 2, FACT_COLUMNS = 2, FACTS_MOST = 6 };
typedef struct {
    char token[TOKEN_SIZE];
    char buttons[PLAY_BUTTONS][64]; // the second starts the game for two at linked boards
    int button_count;
    char facts[FACT_COLUMNS][FACTS_MOST][128];
    int fact_count[FACT_COLUMNS];
    char summary[4096];
} game_page;

void game_page_parse(game_page *page, const char *token, char *text);

// What the menu over a running game offers.
enum { STATES_MOST = 60, INPUTS_MOST = 64, SETTINGS_MOST = 12, CHOICES_MOST = 96 };
typedef struct {
    int has_states;
    struct { char token[TOKEN_SIZE], title[64]; } states[STATES_MOST];
    int state_count;
    struct { int slot; char id[32], name[48], buttons[72]; } inputs[INPUTS_MOST]; // of the guns
    int input_count;
    // What else can be changed; the Mac knows what it is and does. `value`: what it is now, in words.
    struct { char id[24], title[48], value[96]; } settings[SETTINGS_MOST];
    int setting_count;
    struct { int setting, is_chosen; char token[40], title[96]; } choices[CHOICES_MOST];
    int choice_count;
    char said[96]; // for the user
} game_options;

void game_options_parse(game_options *o, char *text);

// Cuts a line off `rest` and splits it; returns how many fields it has, or -1 at the end.
int next_line(char **rest, char **fields, int most);
