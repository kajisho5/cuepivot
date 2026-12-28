#pragma once
#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// Single worker owns the session from connect through close.
typedef struct CPSession CPSession;
typedef struct {
    uint32_t index;
    int state; // 0 idle, 1 running, 2 waiting
    bool loop;
    bool recording;
} CPReading;
typedef struct {
    CPReading first, second;
    uint64_t readUS, notifiedUS;
    uint32_t signals;
} CPSample;

bool cp_has_sdk(void);
CPSession *cp_connect(const char *address, uint32_t *capacity);
// 1 sample, 0 no event, -1 disconnected or unreadable
int cp_next(CPSession *session, CPSample *output);
void cp_close(CPSession *session);

#ifdef __cplusplus
}
#endif
