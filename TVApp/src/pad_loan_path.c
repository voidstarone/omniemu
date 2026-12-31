#include "pad_loan.h"
#include <stdio.h>

void pad_loan_path(const pad_slot pads[PAD_SLOTS], char out[LOAN_PATH]) {
    int length = snprintf(out, LOAN_PATH, "/pads/held?state=");
    for (int i = 0, count = 0; i < PAD_SLOTS; i++) {
        if (!pads[i].is_there) continue;
        uint8_t report[PAD_REPORT];
        pad_report(&pads[i].state, i + 1, report);
        if (count++) out[length++] = ',';
        for (int byte = 0; byte < PAD_REPORT; byte++) length += snprintf(out + length, (size_t)(LOAN_PATH - length), "%02x", report[byte]);
    }
    out[length] = 0;
}
