#include "link.h"
#include <arpa/inet.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include "http.h"

enum { SEARCH_MS = 1200, POLL_MS = 1500, POLL_SOON_MS = 400, POLL_RESTING_MS = 5000, SCOUT_MS = 10000, LOST_AFTER = 3 };

// Everything below that says "locked" is called with the lock held.

static void wait_locked(mac_link *l, pthread_cond_t *wake, int ms) {
    struct timespec until;
    clock_gettime(CLOCK_REALTIME, &until);
    until.tv_nsec += (ms % 1000) * 1000000L;
    until.tv_sec += ms / 1000 + until.tv_nsec / 1000000000;
    until.tv_nsec %= 1000000000;
    pthread_cond_timedwait(wake, &l->lock, &until);
}

static void use_locked(mac_link *l, const mac *m) {
    l->news.current = *m;
    l->news.state = LINK_ASKING;
    l->news.code[0] = 0;
    l->news.play = PLAY_IDLE;
    l->revision[0] = 0;
    if (keys_get(m->id, l->key) != 0) l->key[0] = 0;
    keys_set_last_mac(m->id);
    snprintf(l->news.last_mac, sizeof l->news.last_mac, "%s", m->id);
    fprintf(stderr, "using the Mac at %s\n", inet_ntoa(m->address));
}

static void search(mac_link *l) {
    mac_list found;
    macs_find(&found, SEARCH_MS);
    pthread_mutex_lock(&l->lock);
    l->wants_search = 0;
    l->news.macs = found;
    l->chosen_mac = -1;
    if (found.count == 1) use_locked(l, &found.all[0]);
    else l->news.state = found.count ? LINK_CHOOSING : LINK_SEARCHING;
    pthread_mutex_unlock(&l->lock);
}

static int has_mac(const mac_list *list, const char *id) {
    for (int i = 0; i < list->count; i++) if (strcmp(list->all[i].id, id) == 0) return 1;
    return 0;
}

// Another Mac may open OmniEmu later, or have been missed. A game has the network to itself.
static void *look_around(void *argument) {
    mac_link *l = argument;
    pthread_mutex_lock(&l->lock);
    while (l->runs) {
        wait_locked(l, &l->scout_wake, SCOUT_MS);
        if (!l->runs || l->news.state != LINK_READY || l->is_busy_elsewhere) continue;
        pthread_mutex_unlock(&l->lock);
        mac_list found;
        int count = macs_find(&found, SEARCH_MS);
        pthread_mutex_lock(&l->lock);
        // A list that the user picks from stays as it is.
        if (count < 0 || l->news.state != LINK_READY || l->wants_choice || l->wants_search) continue;
        // The one in use is there, even if its answer was lost.
        if (!has_mac(&found, l->news.current.id)) {
            if (found.count == MACS_MOST) found.count--;
            found.all[found.count++] = l->news.current;
        }
        l->news.macs = found;
    }
    pthread_mutex_unlock(&l->lock);
    return NULL;
}

static http_answer ask(mac_link *l, const char *method, const char *path) {
    return http_ask(l->news.current.address, l->key, method, path); // only this thread changes these
}

static void read_play_locked(mac_link *l, char **f, int fields) {
    static const char *const names[] = {"idle", "copying", "starting", "playing", "failed", "spent"};
    for (int i = 0; fields >= 2 && i < 6; i++) if (strcmp(f[1], names[i]) == 0) l->news.play = (play_state)i;
    if (l->news.play == PLAY_COPYING) l->news.percent = fields > 2 ? atoi(f[2]) : 0;
    if (l->news.play == PLAY_FAILED || l->news.play == PLAY_SPENT) snprintf(l->news.reason, sizeof l->news.reason, "%s", fields > 2 ? f[2] : "");
}

static void load_library(mac_link *l, const char *revision) {
    http_answer a = ask(l, "GET", "/library");
    library *fresh = a.status == 200 ? library_parse(a.body) : (free(a.body), NULL);
    if (!fresh) return;
    pthread_mutex_lock(&l->lock);
    library_free(l->fresh);
    l->fresh = fresh;
    snprintf(l->revision, sizeof l->revision, "%s", revision);
    if (!l->wants_choice && !l->wants_search) l->news.state = LINK_READY;
    pthread_mutex_unlock(&l->lock);
}

// Returns 0 when the Mac does not answer.
static int check(mac_link *l) {
    http_answer a = ask(l, "GET", "/status");
    if (a.status == 200) {
        char *rest = a.body, *f[3], revision[TOKEN_SIZE] = "";
        pthread_mutex_lock(&l->lock);
        for (int fields; (fields = next_line(&rest, f, 3)) >= 0;) {
            if (fields == 2 && strcmp(f[0], "revision") == 0) snprintf(revision, sizeof revision, "%s", f[1]);
            // One that is about to be asked for makes this old.
            if (strcmp(f[0], "play") == 0 && !l->wanted_play[0]) read_play_locked(l, f, fields);
        }
        int is_new = strcmp(revision, l->revision) != 0;
        pthread_mutex_unlock(&l->lock);
        if (is_new) load_library(l, revision);
    } else if (a.status == 401 || a.status == 403) {
        if (a.status == 401) {
            http_answer pair = ask(l, "POST", "/pair");
            free(pair.body);
        }
        pthread_mutex_lock(&l->lock);
        l->news.state = a.status == 401 ? LINK_ASKING : LINK_REFUSED;
        keys_code(l->key, l->news.code);
        pthread_mutex_unlock(&l->lock);
    }
    free(a.body);
    return a.status != 0;
}

static void do_wishes(mac_link *l) {
    char page[TOKEN_SIZE], play[TOKEN_SIZE], path[64], options[sizeof l->wanted_options], pads[sizeof l->wanted_pads];
    pthread_mutex_lock(&l->lock);
    memcpy(page, l->wanted_page, sizeof page);
    memcpy(play, l->wanted_play, sizeof play);
    int players = l->wanted_players, posts = l->options_post;
    memcpy(options, l->wanted_options, sizeof options);
    l->wanted_options[0] = 0;
    memcpy(pads, l->wanted_pads, sizeof pads);
    l->wanted_pads[0] = 0;
    l->wanted_page[0] = 0;
    pthread_mutex_unlock(&l->lock);
    if (*pads) {
        snprintf(path, sizeof path, "/pads/%s", pads);
        free(ask(l, "POST", path).body);
    }
    if (*play) {
        snprintf(path, sizeof path, "/play/%s?players=%d", play, players);
        http_answer a = ask(l, "POST", path);
        char *rest = a.body, *f[3];
        int fields = a.status == 200 ? next_line(&rest, f, 3) : 0;
        pthread_mutex_lock(&l->lock);
        if (fields > 0) read_play_locked(l, f, fields);
        else {
            l->news.play = PLAY_FAILED;
            snprintf(l->news.reason, sizeof l->news.reason, "The Mac did not answer.");
        }
        l->wanted_play[0] = 0;
        pthread_mutex_unlock(&l->lock);
        free(a.body);
    }
    if (*page) {
        snprintf(path, sizeof path, "/game/%s", page);
        http_answer a = ask(l, "GET", path);
        if (a.status == 200) {
            pthread_mutex_lock(&l->lock);
            game_page_parse(&l->news.page, page, a.body);
            pthread_mutex_unlock(&l->lock);
        }
        free(a.body);
    }
    if (*options) {
        http_answer a = ask(l, posts ? "POST" : "GET", options);
        pthread_mutex_lock(&l->lock);
        l->news.has_options = a.status == 200;
        if (a.status == 200) game_options_parse(&l->news.options, a.body);
        l->news.options_number++;
        pthread_mutex_unlock(&l->lock);
        free(a.body);
    }
}

static void *run(void *argument) {
    mac_link *l = argument;
    int silent = 0;
    pthread_mutex_lock(&l->lock);
    while (l->runs) {
        if (l->wants_choice) { l->wants_choice = 0; l->news.state = LINK_CHOOSING; }
        if (l->news.state == LINK_CHOOSING && l->chosen_mac >= 0 && l->chosen_mac < l->news.macs.count) {
            mac chosen = l->news.macs.all[l->chosen_mac];
            use_locked(l, &chosen);
        }
        if (l->wants_search || l->news.state == LINK_SEARCHING) {
            pthread_mutex_unlock(&l->lock);
            search(l);
            silent = 0;
            pthread_mutex_lock(&l->lock);
            continue;
        }
        if (l->news.state == LINK_CHOOSING) { wait_locked(l, &l->wake, POLL_MS); continue; }
        pthread_mutex_unlock(&l->lock);
        do_wishes(l);
        silent = check(l) ? 0 : silent + 1;
        pthread_mutex_lock(&l->lock);
        // A Mac that plays is busy, not gone.
        if (silent >= LOST_AFTER && !l->is_busy_elsewhere) { l->news.state = LINK_SEARCHING; continue; }
        if (!l->runs || l->wanted_page[0] || l->wanted_play[0] || l->wanted_options[0] || l->wanted_pads[0] || l->wants_search || l->wants_choice) continue;
        int is_launching = l->news.play == PLAY_COPYING || l->news.play == PLAY_STARTING;
        wait_locked(l, &l->wake, l->is_busy_elsewhere ? POLL_RESTING_MS : is_launching ? POLL_SOON_MS : POLL_MS);
    }
    pthread_mutex_unlock(&l->lock);
    return NULL;
}

#define LOCKED(what) do { pthread_mutex_lock(&l->lock); what; pthread_cond_signal(&l->wake); pthread_mutex_unlock(&l->lock); } while (0)

static void stop_link_thread(mac_link *l) {
    LOCKED(l->runs = 0);
    pthread_join(l->thread, NULL);
}

int link_start(mac_link *l) {
    memset(l, 0, sizeof *l);
    l->chosen_mac = -1;
    l->runs = 1;
    keys_last_mac(l->news.last_mac);
    pthread_mutex_init(&l->lock, NULL);
    pthread_cond_init(&l->wake, NULL);
    pthread_cond_init(&l->scout_wake, NULL);
    if (pthread_create(&l->thread, NULL, run, l) != 0) return -1;
    if (pthread_create(&l->scout, NULL, look_around, l) == 0) return 0;
    stop_link_thread(l);
    return -1;
}

void link_stop(mac_link *l) {
    LOCKED((l->runs = 0, pthread_cond_signal(&l->scout_wake)));
    pthread_join(l->scout, NULL);
    pthread_join(l->thread, NULL);
    library_free(l->fresh);
}

void link_get(mac_link *l, link_news *out) {
    pthread_mutex_lock(&l->lock);
    *out = l->news;
    pthread_mutex_unlock(&l->lock);
}

library *link_take_library(mac_link *l) {
    pthread_mutex_lock(&l->lock);
    library *fresh = l->fresh;
    l->fresh = NULL;
    pthread_mutex_unlock(&l->lock);
    return fresh;
}

void link_choose(mac_link *l, int index) { LOCKED(l->chosen_mac = index); }
void link_search_again(mac_link *l) { LOCKED((l->wants_search = 1, l->news.state = LINK_SEARCHING)); }
void link_show_macs(mac_link *l) { LOCKED((l->wants_choice = 1, l->chosen_mac = -1, l->news.state = LINK_CHOOSING)); }
void link_ask_page(mac_link *l, const char *token) { LOCKED(snprintf(l->wanted_page, TOKEN_SIZE, "%s", token)); }
void link_play(mac_link *l, const char *token, int players) {
    LOCKED((snprintf(l->wanted_play, TOKEN_SIZE, "%s", token), l->wanted_players = players, l->news.play = PLAY_STARTING));
}
void link_ask_options(mac_link *l, int posts, const char *path) {
    LOCKED((snprintf(l->wanted_options, sizeof l->wanted_options, "%s", path), l->options_post = posts));
}
void link_move_pads(mac_link *l, const char *place) { LOCKED(snprintf(l->wanted_pads, sizeof l->wanted_pads, "%s", place)); }
void link_rest(mac_link *l, int rests) {
    pthread_mutex_lock(&l->lock);
    int changes = l->is_busy_elsewhere != rests;
    l->is_busy_elsewhere = rests;
    if (changes) pthread_cond_signal(&l->wake);
    pthread_mutex_unlock(&l->lock);
}

int link_who(mac_link *l, struct in_addr *address, char key[KEY_SIZE]) {
    pthread_mutex_lock(&l->lock);
    int is_ready = l->news.state == LINK_READY;
    *address = l->news.current.address;
    memcpy(key, l->key, KEY_SIZE);
    pthread_mutex_unlock(&l->lock);
    return is_ready;
}
