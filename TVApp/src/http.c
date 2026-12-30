#include "http.h"
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <unistd.h>

// A picture may have to come from the internet first.
enum { MAC_PORT = 48111, CONNECT_MS = 1500, ANSWER_S = 30, LARGEST = 16 << 20 };

static int reach(struct in_addr address) {
    int s = socket(AF_INET, SOCK_STREAM, 0);
    if (s < 0) return -1;
    struct sockaddr_in to = {.sin_family = AF_INET, .sin_port = htons(MAC_PORT), .sin_addr = address};
    int flags = fcntl(s, F_GETFL);
    fcntl(s, F_SETFL, flags | O_NONBLOCK);
    if (connect(s, (struct sockaddr *)&to, sizeof to) != 0) {
        struct pollfd p = {.fd = s, .events = POLLOUT};
        int error = 1;
        socklen_t length = sizeof error;
        if (errno != EINPROGRESS || poll(&p, 1, CONNECT_MS) != 1 ||
            getsockopt(s, SOL_SOCKET, SO_ERROR, &error, &length) != 0 || error) { close(s); return -1; }
    }
    fcntl(s, F_SETFL, flags);
    struct timeval wait = {.tv_sec = ANSWER_S};
    setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &wait, sizeof wait);
    setsockopt(s, SOL_SOCKET, SO_SNDTIMEO, &wait, sizeof wait);
#ifdef SO_NOSIGPIPE
    int yes = 1;
    setsockopt(s, SOL_SOCKET, SO_NOSIGPIPE, &yes, sizeof yes);
#endif
    return s;
}

int http_read(char *data, size_t size, http_answer *out) {
    char *body = NULL;
    for (size_t i = 0; i + 3 < size && !body; i++) if (memcmp(data + i, "\r\n\r\n", 4) == 0) { data[i] = 0; body = data + i + 4; }
    if (!body || sscanf(data, "HTTP/1.1 %d", &out->status) != 1) return -1;
    size_t length = size - (size_t)(body - data), wanted = 0;
    int is_told = 0;
    for (char *line = strstr(data, "\r\n"); line; line = strstr(line + 2, "\r\n"))
        if (strncasecmp(line + 2, "content-length:", 15) == 0) { wanted = strtoul(line + 17, NULL, 10); is_told = 1; }
    if (!is_told || wanted > length || !(out->body = malloc(wanted + 1))) return -1; // cut off
    memcpy(out->body, body, wanted);
    out->body[wanted] = 0;
    out->size = wanted;
    return 0;
}

http_answer http_ask(struct in_addr address, const char *key, const char *method, const char *path) {
    http_answer answer = {0};
    int s = reach(address);
    if (s < 0) return answer;
#ifndef MSG_NOSIGNAL
#define MSG_NOSIGNAL 0
#endif
    char request[512];
    int length = snprintf(request, sizeof request, "%s %s HTTP/1.1\r\nHost: omniemu\r\nX-OmniEmu-Key: %s\r\n\r\n", method, path, key);
    size_t size = 0, room = 64 << 10;
    char *data = malloc(room);
    if (length < (int)sizeof request && send(s, request, (size_t)length, MSG_NOSIGNAL) == length) {
        for (ssize_t got; data && (got = recv(s, data + size, room - size, 0)) > 0;) {
            size += (size_t)got;
            if (size < room) continue;
            if (room >= LARGEST) break;
            room *= 2;
            char *more = realloc(data, room);
            if (!more) break;
            data = more;
        }
    }
    close(s);
    if (data && http_read(data, size, &answer) != 0) answer = (http_answer){0};
    free(data);
    return answer;
}
