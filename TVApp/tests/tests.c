#include <stdlib.h>
// Runs on the Mac: ./test.sh
#include <assert.h>
#include <stdio.h>
#include <string.h>
#include "game_menu.h"
#include "assembler.h"
#include "box.h"
#include "browser.h"
#include "gun.h"
#include "gun_choice.h"
#include "http.h"
#include "keys.h"
#include "macs.h"
#include "gamecube.h"
#include "pad_loan.h"
#include "pads.h"
#include "sound_buffer.h"
#include "turn.h"

static uint32_t got[64]; static size_t sizes[64]; static int count;
static void on_frame(void *c, const uint8_t *d, size_t size, uint32_t number) {
    (void)c;
    for (size_t i = 0; i < size; i++) assert(d[i] == (uint8_t)(number * 7 + i / PACKET_PAYLOAD));
    got[count] = number; sizes[count++] = size;
}
static void add(assembler *a, uint32_t number, int part, int parts, int key) {
    uint8_t data[PACKET_HEADER + PACKET_PAYLOAD], body[PACKET_PAYLOAD];
    memset(body, (int)(uint8_t)(number * 7 + (uint32_t)part), sizeof body);
    packet p = {.session = 5, .type = PACKET_VIDEO, .flags = key ? FLAG_KEY_FRAME : 0, .number = number,
                .part = (uint16_t)part, .parts = (uint16_t)parts, .payload = body,
                .size = part + 1 == parts ? 100 : PACKET_PAYLOAD}, read;
    size_t length = packet_write(&p, data);
    assert(packet_read(data, length, &read) == 0 && read.session == 5 && read.number == number);
    assembler_add(a, &read);
}
static void whole(assembler *a, uint32_t n, int key) { for (int i = 0; i < 3; i++) add(a, n, i, 3, key); }
static void expect(const uint32_t *want, int n) {
    assert(count == n);
    for (int i = 0; i < n; i++) assert(got[i] == want[i]);
    count = 0;
}
#define EXPECT(...) expect((uint32_t[]){__VA_ARGS__}, sizeof((uint32_t[]){__VA_ARGS__}) / 4)

static library *some_games(void) {
    return library_parse(strdup(
        "omniemu\t1\nshelf\trecent\tContinue Playing\ngame\taa\tg\tTime Crisis 2\t2001\n"
        "shelf\tcovers\tPlayStation 2\ngame\tbb\t\tOkami\t2006\ngame\taa\tg\tTime Crisis 2\t2001\n"
        "nonsense\nshelf\tcovers\tDOS\ngame\tcc\tf\tDOOM\t\n"));
}

static void test_library(void) {
    assert(!library_parse(strdup("something else\n")));
    assert(!library_parse(strdup("")));
    library *all = some_games();
    assert(all->count == 3 && all->shelves[0].is_recent && all->shelves[1].count == 2);
    assert(all->shelves[2].games[0].is_favorite && !*all->shelves[2].games[0].year && library_has_guns(all));
    library *guns = library_only_guns(all);
    assert(guns->count == 2 && guns->shelves[1].count == 1 && strcmp(guns->shelves[1].games[0].token, "aa") == 0);

    browser b = {0};
    browser_show(&b, all, (bar_state){0, -1});
    assert(b.row == 0);
    browser_move(&b, 0, 1); browser_move(&b, 1, 0); browser_move(&b, 1, 0);
    assert(b.row == 1 && strcmp(browser_chosen(&b)->token, "aa") == 0);
    browser_show(&b, guns, (bar_state){1, -1});
    assert(b.row == 1 && strcmp(browser_chosen(&b)->token, "aa") == 0); // the choice stays with the game
    browser_show(&b, all, (bar_state){0, -1});
    browser_move(&b, 0, 5);
    assert(b.row == 2);
    for (int i = 0; i < 200; i++) browser_step(&b, 0.016f);
    area tile = browser_tile(&b, 2, 0);
    assert(tile.y > 0 && tile.y + tile.h < POINTS_HIGH);
    int row, column;
    assert(browser_at(&b, tile.x + 5, tile.y + 5, &row, &column) && row == 2 && column == 0);
    assert(!browser_at(&b, 2, tile.y + 5, &row, &column));
    browser_move(&b, 0, -9); browser_move(&b, 1, 0);
    assert(b.row == ROW_BAR && b.bar_button == 1 && !browser_chosen(&b));
    browser_move(&b, 0, 1); assert(b.row == 0 && b.bar_button == b.bar.games);
    library *none = library_parse(strdup("omniemu\t1\n"));
    browser_show(&b, none, (bar_state){-1, -1});
    browser_move(&b, 1, 1); browser_step(&b, 0.016f);
    assert(!browser_chosen(&b));
    browser_free(&b);
    library_free(none); library_free(guns); library_free(all);

    game_page page;
    char text[] = "button\tContinue\nbutton\t2 Players\nbutton\tno\nfact\t0\t2001\nfact\t1\tPlayStation 2\nfact\t9\tno\nsummary\tShoot.\n";
    game_page_parse(&page, "aa", text);
    assert(page.fact_count[0] == 1 && page.fact_count[1] == 1 && strcmp(page.summary, "Shoot.") == 0);
}

static void test_bar(void) {
    library *all = some_games();
    browser b = {0};
    browser_show(&b, all, (bar_state){BAR_ALL_GAMES, -1});
    browser_move(&b, 0, -1); browser_move(&b, 1, 0); browser_move(&b, 1, 0);
    assert(b.row == ROW_BAR && b.bar_button == BAR_GUN_GAMES); // no pads yet
    browser_set_bar(&b, (bar_state){BAR_ALL_GAMES, BAR_PADS_ON_MAC});
    assert(b.bar_button == BAR_GUN_GAMES);                      // the choice stays
    browser_move(&b, 1, 0); assert(b.bar_button == BAR_PADS_HERE);
    browser_show(&b, all, (bar_state){BAR_ALL_GAMES, BAR_PADS_HERE});
    assert(b.row == ROW_BAR && b.bar_button == BAR_PADS_HERE);
    area here = browser_bar_button(&b, BAR_PADS_HERE), mac = browser_bar_button(&b, BAR_PADS_ON_MAC), games = browser_bar_button(&b, 0);
    assert(here.x > 250 && here.x + here.w == mac.x && mac.x + mac.w < games.x);
    int row, column;
    assert(browser_at(&b, mac.x + 5, mac.y + 5, &row, &column) && row == ROW_BAR && column == BAR_PADS_ON_MAC);
    browser_set_bar(&b, (bar_state){-1, BAR_PADS_HERE});
    assert(browser_bar_button(&b, BAR_PADS_ON_MAC).x > mac.x);  // at the right edge
    browser_move(&b, -1, 0); assert(b.bar_button == BAR_PADS_HERE);
    browser_set_bar(&b, (bar_state){-1, -1});
    assert(b.row == 0 && !browser_at(&b, games.x + 5, games.y + 5, &row, &column));
    browser_free(&b);
    library_free(all);
}

static void test_shakes(void) {
    pad_board b;
    pad_state idle = {0};
    assert(pad_board_init(&b) == 0 && !pad_board_has_shakes(&b));
    pad_board_put(&b, 7, &idle); pad_board_put(&b, 9, &idle);
    pad_board_shake(&b, (uint8_t[PAD_SLOTS]){10, 200});
    assert(pad_board_strength(&b, 7) == 10 && pad_board_strength(&b, 9) == 200 && !pad_board_strength(&b, 8) && pad_board_has_shakes(&b));
    pad_board_remove(&b, 9); pad_board_put(&b, 8, &idle);
    assert(!pad_board_strength(&b, 8)); // the slot's next pad
    pad_board_rest(&b);
    assert(!pad_board_strength(&b, 7) && !pad_board_has_shakes(&b));

    uint8_t told[GAMECUBE_SHAKE] = {0};
    assert(gamecube_shake((uint8_t[]){0, 0, 0, 0}, told) && !gamecube_shake((uint8_t[]){31, 0, 0, 0}, told));
    assert(gamecube_shake((uint8_t[]){0, 32, 0, 255}, told) && memcmp(told, (uint8_t[]){0x11, 0, 1, 0, 1}, sizeof told) == 0);
}

// TVPadsTests.swift reads the same.
static void test_loan(void) {
    pad_slot pads[PAD_SLOTS] = {0};
    char path[LOAN_PATH];
    pad_loan_path(pads, path); assert(strcmp(path, "/pads/held?state=") == 0);
    pads[1] = (pad_slot){.is_there = 1, .state = {.model = PAD_GAMECUBE, .buttons = 1 << PAD_A | 1 << PAD_START, .sticks = {32767, -32767}, .triggers = {255}}};
    pad_loan_path(pads, path); assert(strcmp(path, "/pads/held?state=02030801ff7f018000000000ff00") == 0);
    for (int i = 0; i < PAD_SLOTS; i++) pads[i] = pads[1];
    pad_loan_path(pads, path); assert(strlen(path) == 17 + 8 * 29 - 1);
}

static void test_pads(void) {
    pad_presses p = {0};
    char text[] = "pads\ttv\npress\tright\npress\tok\npress\tnonsense\npress\tback\n", other[] = "omniemu\t1\n", odd[] = "pads\tmoon\n";
    int lends = 1;
    assert(pad_news_parse(text, &p, &lends) == PADS_ON_TV && !lends && p.count == 3 && strcmp(pad_place_word(PADS_ON_MAC), "mac") == 0);
    pad_presses none = {0};
    assert(pad_news_parse(other, &none, &lends) == PADS_UNKNOWN && pad_news_parse(odd, &none, &lends) == PADS_UNKNOWN && !none.count);
    char wanted[] = "pads\tmac\nlend\n";
    assert(pad_news_parse(wanted, &none, &lends) == PADS_ON_MAC && lends);
    input in = {0};
    pads_use(&p, PADS_DO_ALL, &in); assert(in.across == 1 && in.ok && in.remote_back && !in.menu);
    in = (input){0}; pads_use(&p, PADS_STAY, &in); assert(in.ok && !in.back);
    p.all[p.count++] = PAD_MENU;
    in = (input){0}; pads_use(&p, PADS_OPEN_MENU, &in); assert(in.menu && !in.ok && !in.across && !in.back && !in.remote_back);
}

static void test_menu_settings(void) {
    static game_options o, changed;
    char text[] = "states\tnone\nsetting\tpicture\tPicture\tSlot Mask\n"
                  "choice\tpicture\ta\tA\t0\nchoice\tpicture\tb\tB\t0\nchoice\tpicture\tc\tC\t0\nchoice\tpicture\td\tD\t0\n"
                  "choice\tpicture\te\tE\t0\nchoice\tpicture\tf\tF\t0\nchoice\tpicture\tslotMask\tSlot Mask\t1\n"
                  "setting\tplayer1\tPlayer 1\tAutomatic (Blue Controller)\nchoice\tplayer1\tautomatic\tAutomatic\t1\nchoice\tnobody\tx\tX\t1\n";
    char fewer[] = "states\tnone\nsetting\tpicture\tPicture\tA\nchoice\tpicture\ta\tA\t1\n";
    game_options_parse(&o, text);
    game_options_parse(&changed, fewer);
    assert(o.setting_count == 2 && o.choice_count == 8 && o.choices[7].setting == 1);
    game_menu m = {0};
    menu_answer old = {&o, 1}, now = {&o, 2}, later = {&changed, 3};
    const input idle = {0}, ok = {.ok = 1}, down = {.down = 1}, back = {.back = 1};
    game_menu_step(&m, &(input){.menu = 1}, "A", old);
    game_menu_step(&m, &idle, "A", now);
    assert(m.dialog.count == 3 && strcmp(m.labels[1], "Settings\xE2\x80\xA6") == 0);
    game_menu_step(&m, &down, "A", now); game_menu_step(&m, &ok, "A", now);
    assert(m.screen == MENU_SETTINGS && strcmp(m.labels[1], "Player 1:  Automatic (Blue Controller)") == 0);
    game_menu_step(&m, &ok, "A", now);
    assert(m.screen == MENU_CHOICES && m.page == 1 && m.dialog.chosen == 0 && strcmp(m.labels[0], "\xE2\x80\xA2  Slot Mask") == 0);
    game_menu_step(&m, &down, "A", now); game_menu_step(&m, &ok, "A", now); // More
    assert(m.page == 0 && m.dialog.count == 8);
    m.wish[0] = 0;
    game_menu_step(&m, &ok, "A", now);
    assert(strcmp(m.wish, "/menu/set/picture/a") == 0 && m.wish_posts && m.screen == MENU_CHOICES); // to try another
    game_menu_step(&m, &back, "A", now); game_menu_step(&m, &down, "A", now); game_menu_step(&m, &ok, "A", now);
    assert(m.screen == MENU_CHOICES && m.setting == 1);
    game_menu_step(&m, &idle, "A", later); assert(m.screen == MENU_SETTINGS); // the player is gone
    game_menu_step(&m, &back, "A", later); assert(m.screen == MENU_MAIN);
}

static void test_gun_choice(void) {
    gun_choice c = {0};
    gun_choice_update(&c, 0, 1, 0); assert(!c.asks);
    gun_choice_update(&c, 1, 0, 1); assert(!c.asks);       // nothing to show
    gun_choice_update(&c, 1, 1, 2); assert(c.asks);
    gun_choice_answer(&c, 1); assert(c.only_guns && !c.asks);
    gun_choice_update(&c, 2, 1, 3); assert(!c.asks);       // once is enough
    gun_choice_update(&c, 0, 1, 10); gun_choice_update(&c, 0, 1, 2000);
    gun_choice_update(&c, 1, 1, 2100); assert(c.only_guns && !c.asks); // it only started anew
    gun_choice_update(&c, 0, 1, 3000); gun_choice_update(&c, 0, 1, 9000); assert(!c.only_guns);
    gun_choice_update(&c, 1, 1, 9100); assert(c.asks);
}

static void test_macs(void) {
    mac_list list = {0};
    struct in_addr wifi = {1}, cable = {2};
    char den[] = "OmniEmu!\t1\tAB-1\tDen\n", again[] = "OmniEmu!\t1\tAB-1\tDen\n", loft[] = "OmniEmu!\t1\tAB-2\tLoft\n";
    char newer[] = "OmniEmu!\t2\tAB-3\tNewer\n", noise[] = "hello";
    assert(macs_add(&list, den, wifi) && !macs_add(&list, again, cable) && macs_add(&list, loft, cable));
    assert(!macs_add(&list, newer, wifi) && !macs_add(&list, noise, wifi) && list.count == 2);
    assert(strcmp(list.all[1].name, "Loft") == 0 && list.all[0].address.s_addr == 1);
}

static void test_http(void) {
    http_answer a = {0};
    char whole[] = "HTTP/1.1 200 ok\r\nContent-Length: 2\r\n\r\nhi", cut[] = "HTTP/1.1 200 ok\r\nContent-Length: 9\r\n\r\nhi";
    assert(http_read(whole, sizeof whole - 1, &a) == 0 && a.status == 200 && a.size == 2 && strcmp(a.body, "hi") == 0);
    free(a.body);
    assert(http_read(cut, sizeof cut - 1, &a) != 0);
    char code[5];
    keys_code("00270faaaa", code); // the Mac's tests have the same
    assert(strcmp(code, "9999") == 0);
    char key[KEY_SIZE];
    assert(keys_get("../elsewhere", key) != 0);
}

// The menu's own drawing is not needed: the left half is one button, the right half the other.
int view_dialog_at(const dialog *d, float x, float y) { (void)d; return y < 0 ? -1 : x > 500; }

static void test_game_menu(void) {
    game_menu m = {0};
    menu_answer none = {0};
    assert(game_menu_step(&m, &(input){.ok = 1, .back = 1, .clicked = 1, .has_pointer = 1}, "A", none) == MENU_NOTHING && !m.is_open); // a gun in the game
    game_menu_step(&m, &(input){.menu = 1}, "A", none);
    assert(m.is_open && m.dialog.chosen == 0);
    game_menu_step(&m, &(input){.menu = 1}, "A", none);
    assert(!m.is_open);
    game_menu_step(&m, &(input){.back = 1, .remote_back = 1}, "A", none);
    assert(m.is_open);
    assert(game_menu_step(&m, &(input){.ok = 1}, "A", none) == MENU_NOTHING && !m.is_open); // resumes
    game_menu_step(&m, &(input){.menu = 1}, "A", none);
    game_menu_step(&m, &(input){.across = 1}, "A", none);
    assert(game_menu_step(&m, &(input){.clicked = 1, .has_pointer = 1, .y = -1}, "A", none) == MENU_NOTHING && m.is_open); // beside it
    assert(game_menu_step(&m, &(input){.clicked = 1, .has_pointer = 1, .x = 900}, "A", none) == MENU_EXITS_GAME && !m.is_open);
}

static void test_menu_with_options(void) {
    static game_options o;
    char text[] = "said\tState Saved\nstates\tusable\nstate\tab\tToday\nstate\tquick\tQuick State\n"
                  "gun\t1\ttrigger\tT\tTrigger\ngun\t1\tbutton_cross\tCross\tRear Barrel\ngun\t2\ttrigger\tT\tTrigger\n";
    game_options_parse(&o, text);
    assert(o.has_states && o.state_count == 2 && o.input_count == 3 && strcmp(o.inputs[1].buttons, "Rear Barrel") == 0);
    game_menu m = {0};
    menu_answer old = {&o, 4}, now = {&o, 5}, later = {&o, 6}, lost = {NULL, 7};
    input idle = {.gun = {{.is_there = 1}}}, ok = idle, down = idle, up = idle, shot = idle;
    ok.ok = ok.remote_ok = 1; down.down = 1; up.down = -1; (void)up;
    shot.gun[0].pressed = shot.gun[0].held = 1 << 4;
    game_menu_step(&m, &(input){.menu = 1}, "A", old);
    assert(m.is_open && strcmp(m.wish, "/menu") == 0 && !m.wish_posts && m.dialog.count == 2); // of another game
    game_menu_step(&m, &(input){.across = 1}, "A", old);
    game_menu_step(&m, &idle, "A", now);
    assert(m.dialog.count == 5 && m.dialog.chosen == 4 && strcmp(m.labels[3], "Gun Buttons\xE2\x80\xA6") == 0); // still Exit
    m.dialog.chosen = 1; game_menu_step(&m, &ok, "A", now);
    assert(m.screen == MENU_WAITS && strcmp(m.wish, "/menu/save") == 0 && m.wish_posts);
    game_menu_step(&m, &idle, "A", later);
    assert(m.screen == MENU_SAYS && strcmp(m.dialog.title, "State Saved") == 0);
    game_menu_step(&m, &ok, "A", later); assert(m.screen == MENU_MAIN);
    m.dialog.chosen = 2; game_menu_step(&m, &ok, "A", later); assert(m.screen == MENU_STATES && m.dialog.count == 3);
    game_menu_step(&m, &ok, "A", later); assert(m.screen == MENU_ASKS_TO_LOAD);
    game_menu_step(&m, &ok, "A", later); assert(strcmp(m.wish, "/menu/load/ab") == 0 && m.is_open);
    game_menu_step(&m, &idle, "A", lost); assert(m.screen == MENU_SAYS && m.is_open);
    game_menu_step(&m, &(input){.menu = 1}, "A", lost); assert(!m.is_open);

    game_menu_step(&m, &(input){.menu = 1}, "A", old);
    game_menu_step(&m, &idle, "A", now);
    m.dialog.chosen = 3; game_menu_step(&m, &ok, "A", now); assert(m.screen == MENU_BUTTONS && m.dialog.count == 3);
    game_menu_step(&m, &down, "A", now); game_menu_step(&m, &ok, "A", now); assert(m.screen == MENU_TAKES_BUTTON);
    game_menu_step(&m, &shot, "A", now); assert(m.screen == MENU_TAKES_BUTTON); // the one that chose, not let go yet
    game_menu_step(&m, &idle, "A", now); game_menu_step(&m, &shot, "A", now);
    assert(m.screen == MENU_BUTTONS && strcmp(m.wish, "/menu/gun/1/button_cross?button=4") == 0);
    game_menu_step(&m, &down, "A", later); game_menu_step(&m, &ok, "A", later); game_menu_step(&m, &ok, "A", later);
    assert(strcmp(m.wish, "/menu/gun/1/button_cross") == 0);
    game_menu_step(&m, &(input){.back = 1}, "A", lost); assert(m.is_open && m.screen == MENU_MAIN);
}

static void test_gun_taps(void) {
    gun g; uint8_t r[GUN_REPORT]; gun_init(&g, 1);
    gun_event(&g, 1, 7, 1); gun_event(&g, 1, 7, 0); // down and up at once
    assert(gun_hold_taps(&g, 1000)); gun_report(&g, r); assert(r[9] == 1 << 4);
    assert(!gun_hold_taps(&g, 1050) && gun_hold_taps(&g, 1100)); gun_report(&g, r); assert(!r[9]);
    gun_event(&g, 1, 272, 1); gun_event(&g, 1, 272, 0); assert(!gun_hold_taps(&g, 2000)); // the trigger is as it is
    gun_event(&g, 1, 16, 1); gun_report(&g, r); assert(r[9] == 1 << 6);
    gun_event(&g, 1, 4, 1); gun_report(&g, r); assert(r[9] == (1 << 6 | 1 << 5));
}

static void test_gun_gate(void) {
    gun_gate gate = {0};
    uint8_t shot[GUN_REPORT] = {[1] = 7, [9] = 1}, rest[GUN_REPORT] = {[1] = 7}, r[GUN_REPORT];
    memcpy(r, shot, sizeof r); gun_gate_pass(&gate, 0, r); assert(r[9] == 1);
    memcpy(r, shot, sizeof r); gun_gate_pass(&gate, 1, r); assert(r[9] == 0 && r[1] == 7);
    memcpy(r, shot, sizeof r); gun_gate_pass(&gate, 0, r); assert(r[9] == 0); // still held from the menu
    memcpy(r, rest, sizeof r); gun_gate_pass(&gate, 0, r);
    memcpy(r, shot, sizeof r); gun_gate_pass(&gate, 0, r); assert(r[9] == 1);
}

static int is_near(float a, float b) { return a - b < 0.01f && b - a < 0.01f; }
static const box_quad *side(const box_quad *quads, int count, box_side wanted) {
    for (int i = 0; i < count; i++) if (quads[i].side == wanted) return &quads[i];
    return NULL;
}

// The same as BoxGeometryTests in OmniEmu.
static void test_box(void) {
    const box_shape shape = {.width = 200 / 300.0f, .depth = 0.1f};
    const area front = {10, 20, 200, 300};
    box_quad q[BOX_QUADS];
    assert(box_quads(&shape, front, 0, 0, q) == 1 && q[0].side == BOX_FRONT && q[0].outline == 15 && is_near(q[0].brightness, 1));
    area at = box_bounds(q, 1);
    assert(is_near(at.x, 10) && is_near(at.y, 20) && is_near(at.w, 200) && is_near(at.h, 300));
    int count = box_quads(&shape, front, 28, 0, q);
    const box_quad *f = side(q, count, BOX_FRONT), *s = side(q, count, BOX_SPINE);
    assert(count == 2 && f && s && !(f->outline & 8) && !(s->outline & 2));
    for (int i = 0; i < 4; i += 2) { // the spine's right edge is the front's left one
        assert(is_near(s->corners[i + 1].x / s->corners[i + 1].w, f->corners[i].x / f->corners[i].w));
        assert(is_near(s->corners[i + 1].y / s->corners[i + 1].w, f->corners[i].y / f->corners[i].w));
    }
    assert(s->corners[0].x / s->corners[0].w < s->corners[1].x / s->corners[1].w);
    count = box_quads(&shape, front, 180, 0, q);
    assert(count == 1 && q[0].side == BOX_BACK && q[0].corners[0].x / q[0].corners[0].w < q[0].corners[1].x / q[0].corners[1].w);
    count = box_quads(&shape, front, 0, 30, q);
    assert(count == 2 && side(q, count, BOX_BOTTOM));
    count = box_quads(&shape, front, 0, -30, q);
    assert(count == 2 && side(q, count, BOX_TOP));
    const box_shape round = {.width = 200 / 300.0f, .depth = 0.1f, .corner = 0.03f};
    for (int yaw = 0; yaw < 360; yaw += 7) for (int pitch = -55; pitch <= 55; pitch += 5)
        assert(box_quads(&round, front, (float)yaw, (float)pitch, q) <= BOX_QUADS);
    assert(side(q, box_quads(&round, front, 28, 0, q), BOX_CORNER));
}

static void rest(box_turn *t) { for (int i = 0; i < 300; i++) turn_step(t, 0.016f); }
static void test_turn(void) {
    box_turn t = {0};
    turn_to(&t, TURN_RESTING_YAW);
    assert(turn_step(&t, 0.1f)); // the longest step there is
    rest(&t);
    assert(t.yaw.at == TURN_RESTING_YAW && !turn_step(&t, 0.016f));
    turn_by(&t, 360, 80);
    rest(&t);
    assert(t.yaw.at == 388 && t.pitch.at == 55);
    turn_to(&t, 0);
    assert(t.yaw.wanted == 360 && t.pitch.wanted == 0); // not all the way back
    rest(&t);
    turn_drag(&t, 100, 0, 0.016f);
    assert(is_near(t.yaw.at, 405));
    turn_let_go(&t);
    assert(t.yaw.wanted > 405);
}

int main(void) {
    test_box();
    test_turn();
    test_game_menu();
    test_menu_with_options();
    test_gun_taps();
    test_gun_gate();
    static assembler a;
    assert(assembler_init(&a, on_frame, NULL) == 0);
    whole(&a, 7, 0); assert(count == 0 && a.needs_key);                       // nothing before a key frame
    add(&a, 8, 2, 3, 1); add(&a, 8, 0, 3, 1); add(&a, 8, 0, 3, 1); add(&a, 8, 1, 3, 1); // parts in any order, one twice
    assert(sizes[0] == 2 * PACKET_PAYLOAD + 100); EXPECT(8);
    whole(&a, 10, 0); assert(count == 0 && !a.needs_key); whole(&a, 9, 0); EXPECT(9, 10); // one overtakes
    add(&a, 11, 0, 3, 0); whole(&a, 12, 0); assert(!a.needs_key);
    whole(&a, 13, 0); assert(count == 0 && a.needs_key);                      // 11 is lost
    whole(&a, 14, 0); assert(count == 0);
    whole(&a, 15, 1); EXPECT(15); assert(!a.needs_key && a.lost == 4);
    add(&a, 11, 1, 3, 0); add(&a, 11, 2, 3, 0); assert(count == 0);           // too late
    whole(&a, 16, 0); EXPECT(16);
    whole(&a, 30, 0); assert(count == 0 && a.needs_key);                      // a long gap
    assembler_reset(&a); whole(&a, 0xFFFFFFFFu, 1); whole(&a, 0, 0); EXPECT(0xFFFFFFFFu, 0); // numbers wrap
    uint8_t bad[PACKET_HEADER] = {0}; packet p; assert(packet_read(bad, sizeof bad, &p) != 0);
    assembler_free(&a);

    static sound_buffer s; static uint8_t in[SOUND_CAPACITY * 4]; static int16_t out[SOUND_CAPACITY * 2];
    for (int i = 0; i < SOUND_CAPACITY * 2; i++) { in[i * 2] = (uint8_t)(i / 2); in[i * 2 + 1] = 1; }
    sound_buffer_write(&s, in, 100); sound_buffer_read(&s, out, 10); assert(out[0] == 0 && sound_buffer_waiting(&s) == 100);
    sound_buffer_write(&s, in, SOUND_START); sound_buffer_read(&s, out, 10); assert(out[0] == 256 && out[2] == 257);
    sound_buffer_write(&s, in, SOUND_MOST); sound_buffer_read(&s, out, 1);
    assert(sound_buffer_waiting(&s) == SOUND_START - 1);                       // old sound is skipped
    sound_buffer_read(&s, out, SOUND_START); assert(out[0] == 0);              // too little left: silence until refilled
    gun g; uint8_t report[GUN_REPORT]; gun_init(&g, 2);
    g.high[0] = 1023; g.high[1] = 767;
    assert(gun_event(&g, 3, 0, 1023) == GUN_MOVED && gun_event(&g, 3, 1, 0) == GUN_MOVED);
    assert(gun_event(&g, 1, 272, 1) == GUN_PRESSED && gun_event(&g, 1, 3, 1) == GUN_PRESSED);
    assert(gun_event(&g, 1, 21, 1) == GUN_NOTHING && gun_event(&g, 1, 272, 2) == GUN_NOTHING); // Y, a repeat
    gun_report(&g, report);
    assert(memcmp(report, (uint8_t[]){1, 0xFF, 0x0F, 0, 0, 0, 0, 0, 0, 9, 0}, GUN_REPORT) == 0);
    gun_event(&g, 1, 22, 1); gun_event(&g, 1, 23, 1); gun_event(&g, 1, 22, 0); gun_event(&g, 1, 272, 0);
    gun_report(&g, report); assert(report[9] == 8 && report[10] == 1);           // up is still held on the stick
    gun_event(&g, 1, 23, 0); gun_event(&g, 1, 23, 0); gun_report(&g, report); assert(report[10] == 0);
    gun_event(&g, 1, 2, 1); gun_report(&g, report); assert(g.player == 1 && report[9] == 8);  // the switch was turned
    gun_event(&g, 1, 21, 1); gun_report(&g, report); assert(report[10] == 2);                 // now Y is down

    test_library();
    test_bar();
    test_pads();
    test_shakes();
    test_loan();
    test_menu_settings();
    test_gun_choice();
    test_macs();
    test_http();
    puts("TV app tests passed");
    return 0;
}
