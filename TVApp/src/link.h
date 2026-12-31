// Keeps in touch with the Mac on a thread of its own.
#pragma once
#include <pthread.h>
#include "keys.h"
#include "library.h"
#include "macs.h"

typedef enum {
    LINK_SEARCHING, // no Mac answers
    LINK_CHOOSING,  // several do, and the user picks one
    LINK_ASKING,    // the user has to allow the TV on the Mac
    LINK_REFUSED,
    LINK_READY,
} link_state;

typedef enum { PLAY_IDLE, PLAY_COPYING, PLAY_STARTING, PLAY_PLAYING, PLAY_FAILED, PLAY_SPENT } play_state;

typedef struct {
    link_state state;
    mac_list macs;
    char last_mac[MAC_ID_SIZE];
    mac current;
    char code[5];
    play_state play;
    int percent;       // while copying
    char reason[256];  // of the failure, or how many coins were put in
    game_page page;    // the one asked for last, once it is there
    game_options options; // of the running game
    int has_options, options_number; // counts the answers, also those without any
} link_news;

typedef struct {
    pthread_t thread, scout; // the second keeps looking for other Macs
    pthread_mutex_t lock;
    pthread_cond_t wake, scout_wake;
    int runs, is_busy_elsewhere;
    link_news news;
    library *fresh;  // not taken yet
    char key[KEY_SIZE], revision[TOKEN_SIZE];
    // What the user wants next.
    char wanted_page[TOKEN_SIZE], wanted_play[TOKEN_SIZE];
    char wanted_options[128], wanted_pads[8];
    int options_post, wanted_players, chosen_mac, wants_search, wants_choice;
} mac_link;

int link_start(mac_link *l); // 0 on success
void link_stop(mac_link *l);
void link_get(mac_link *l, link_news *out);
library *link_take_library(mac_link *l); // NULL unless there is a new one
void link_choose(mac_link *l, int index);
void link_search_again(mac_link *l);
void link_show_macs(mac_link *l); // lets the user pick among those known already
void link_ask_page(mac_link *l, const char *token);
void link_play(mac_link *l, const char *token, int players); // 2: at linked boards
void link_ask_options(mac_link *l, int posts, const char *path); // for the menu over a game
void link_move_pads(mac_link *l, const char *place); // whoever asks for the pads hears how it went
void link_rest(mac_link *l, int rests); // while a game plays, the network is its own
int link_who(mac_link *l, struct in_addr *address, char key[KEY_SIZE]); // 1 when there is a Mac to ask
