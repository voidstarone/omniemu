// What the TV remembers: its secret for each Mac, and the Mac used last.
#pragma once
#include "macs.h"

enum { KEY_SIZE = 33 };

int keys_get(const char *mac_id, char key[KEY_SIZE]); // makes one the first time; 0 on success
void keys_code(const char *key, char code[5]);        // four digits that the Mac shows too
void keys_last_mac(char id[MAC_ID_SIZE]);
void keys_set_last_mac(const char *id);
