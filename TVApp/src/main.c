// OmniEmu on the TV: the Mac's library, and the games it plays here.
#include <stdio.h>
#include "app.h"
#include "box_paint.h"
#include "boxes.h"
#include "game_menu.h"
#include "gamecube.h"
#include "pad_link.h"
#include "pad_loan.h"
#include "paint.h"
#include "pictures.h"
#include "receiver.h"
#include "screen.h"
#include "sdl.h"
#include "sdl_pads.h"
#include "speaker.h"

#define APP_ID "com.omniemu.tv"
#define LOG_FILE "/tmp/omniemu-tv.log"
// The TV only gives the video plane to an app that is already on screen.
enum { FRAMES_BEFORE_VIDEO = 60, IDLE_MS = 25, GAME_MS = 50, SHAKES_MS = 15, MENU_MS = 15, DRAWS_AFTER_CHANGE_MS = 400, POINTER_HIDDEN_AGAIN_MS = 1000 };

// The remote's pointer would lie on the game. The TV brings it back when the remote moves, so it is sent away again.
static void show_pointer(int shows, Uint32 now) {
    static int is_shown = 1;
    static Uint32 hidden_at;
    if (shows == is_shown && (shows || now - hidden_at < POINTER_HIDDEN_AGAIN_MS)) return;
    is_shown = shows;
    hidden_at = now;
    sdl_show_pointer(shows);
}

// Pads do what the remote does, wherever they are connected.
typedef struct { pad_link *on_mac; sdl_pads *on_tv; } all_pads;

static void on_event(void *context, const SDL_Event *e) { sdl_pads_event(context, e); }

static void wait_for_user(receiver *r, const all_pads *all, int wait_ms, pad_reach reach, input *in) {
    pad_link *pads = all->on_mac;
    input_wait(&r->board, wait_ms, (event_listener){on_event, all->on_tv}, in);
    if (in->front) pad_link_rest(pads, in->front < 0);
    pad_presses pressed = pad_link_take(pads);
    pads_use(&pressed, reach, in);
    pressed = sdl_pads_take(all->on_tv);
    if (pad_link_lends(pads)) pressed.count = 0; // they set controls on the Mac
    sdl_pads_shake(all->on_tv);
    pads_use(&pressed, reach, in);
}

// Leaves the screen to the game. Returns 0 when there is none.
static int follow_game(receiver *r, app *a, mac_link *mac, const all_pads *pads, game_menu *menu, input *in) {
    static receiver_state drawn = RECEIVER_WAITING;
    receiver_state state = (receiver_state)atomic_load(&r->state);
    int plays = state == RECEIVER_PLAYING || state == RECEIVER_SILENT;
    link_rest(mac, plays);
    show_pointer(!plays || menu->is_open, sdl.GetTicks());
    if (state == RECEIVER_FAILED) {
        app_game_failed(a, "The TV could not show the picture.");
        receiver_quit_game(r);
        atomic_store(&r->state, RECEIVER_WAITING);
    }
    if (!plays) {
        drawn = RECEIVER_WAITING;
        game_menu_close(menu);
        receiver_pause(r, 0);
        return 0;
    }
    wait_for_user(r, pads, menu->is_open ? MENU_MS : pad_board_has_shakes(r->pads) ? SHAKES_MS : GAME_MS, menu->is_open ? PADS_DO_ALL : PADS_OPEN_MENU, in);
    if (in->leaves) a->leaves = 1;
    int was_open = menu->is_open;
    static link_news news;
    link_get(mac, &news);
    menu_answer answer = {news.has_options ? &news.options : NULL, news.options_number};
    menu_choice choice = game_menu_step(menu, in, a->page.title, answer);
    if (menu->wish[0]) { link_ask_options(mac, menu->wish_posts, menu->wish); menu->wish[0] = 0; }
    if (choice == MENU_EXITS_GAME) receiver_quit_game(r);
    else receiver_pause(r, menu->is_open);
    if (state != drawn || was_open || menu->is_open) {
        app_game_began(a);
        if (state == RECEIVER_SILENT) view_silence(); else view_game();
        if (menu->is_open) { view_dialog(&menu->dialog); view_guns(in->gun); }
        screen_show();
        drawn = state;
    }
    return 1;
}

static void run(receiver *r, app *a, mac_link *mac, const all_pads *pads) {
    input in = {0};
    static game_menu menu;
    Uint32 last = sdl.GetTicks(), draws_until = last + DRAWS_AFTER_CHANGE_MS;
    while (!a->leaves) {
        if (follow_game(r, a, mac, pads, &menu, &in)) { last = sdl.GetTicks(); draws_until = last + DRAWS_AFTER_CHANGE_MS; continue; }
        int draws = (Sint32)(draws_until - sdl.GetTicks()) > 0;
        wait_for_user(r, pads, draws ? 0 : IDLE_MS, app_is_at_home(a) ? PADS_STAY : PADS_DO_ALL, &in);
        if (in.leaves) break;
        Uint32 now = sdl.GetTicks();
        float seconds = (float)(now - last) / 1000;
        last = now;
        int is_used = in.across || in.down || in.ok || in.back || in.has_pointer || in.roll != 0;
        int has_box = boxes_update(); // also while its cover flies
        if (app_step(a, &in, now, seconds > 0.1f ? 0.1f : seconds) || is_used || has_box || pictures_update()) draws_until = now + DRAWS_AFTER_CHANGE_MS;
        if (!draws && (Sint32)(draws_until - now) <= 0) continue;
        app_draw(a);
        view_guns(in.gun);
        screen_show();
    }
}

int main(void) {
    static sound_buffer sound;
    static receiver game;
    static mac_link mac;
    static pad_link pads;
    static pad_board board;
    static sdl_pads own_pads;
    static gamecube cube;
    static pad_loan loan;
    static app library;
    if (!freopen(LOG_FILE, "w", stderr)) return 1;
    setvbuf(stderr, NULL, _IOLBF, 0);
    SDL_Renderer *renderer = sdl_load() == 0 ? screen_open() : NULL;
    if (!renderer || paint_start(renderer) != 0) return 1;
    for (int i = 0; i < FRAMES_BEFORE_VIDEO; i++) { view_background(); screen_show(); }

    game.decoder = ndl_decoder(APP_ID);
    game.sound = &sound;
    game.pads = &board;
    speaker_open(&sound);
    int is_ready = game.decoder && pad_board_init(&board) == 0 && receiver_start(&game) == 0 && link_start(&mac) == 0 && pictures_start(renderer, &mac) == 0 && pad_link_start(&pads, &mac) == 0;
    if (is_ready) {
        int has_boxes = box_paint_start(renderer) == 0 && boxes_start(&mac) == 0;
        app_start(&library, &mac, &pads);
        sdl_pads_start(&own_pads, &board);
        gamecube_start(&cube, &board);
        pad_loan_start(&loan, &mac, &pads, &board);
        run(&game, &library, &mac, &(all_pads){&pads, &own_pads});
        pad_loan_stop(&loan);
        gamecube_stop(&cube);
        pad_link_stop(&pads);
        if (has_boxes) boxes_stop();
        pictures_stop();
        link_stop(&mac);
        app_end(&library);
    }
    receiver_stop(&game);
    speaker_close();
    if (game.decoder) game.decoder->shutdown();
    screen_close();
    return is_ready ? 0 : 1;
}
