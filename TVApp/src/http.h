// Asks the Mac something and waits for the answer.
#pragma once
#include <netinet/in.h>
#include <stddef.h>

typedef struct {
    int status;  // of HTTP; 0 when the Mac could not be reached
    char *body;  // with a 0 after it; free it
    size_t size;
} http_answer;

http_answer http_ask(struct in_addr address, const char *key, const char *method, const char *path);
int http_read(char *data, size_t size, http_answer *out); // 0 on success; copies the body
