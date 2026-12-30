#ifndef HEADPHONER_PREFLIGHT_H
#define HEADPHONER_PREFLIGHT_H
#include <stdbool.h>

// The unmuted preflight tap: EQ may only switch on once the tap has proved it
// hears signal. Portable, so the wait rules can be tested without a Mac.
typedef enum { PREFLIGHT_WAIT, PREFLIGHT_ENGAGE, PREFLIGHT_NO_SIGNAL, PREFLIGHT_TAP_DEAD, PREFLIGHT_BAD_BUFFERS } PreflightAction;
typedef struct {
    double started, lastCallback;
    unsigned long callbacks, signal;
} Preflight;

#define PREFLIGHT_SETTLE .25             // seconds the tap must run before EQ may engage
#define PREFLIGHT_SIGNAL_CALLBACKS 3     // callbacks carrying signal before EQ may engage
#define PREFLIGHT_TAP_DEAD_SECONDS 1.2   // seconds without a new callback: the tap is broken
#define PREFLIGHT_SILENT_LIMIT 8         // seconds of silence before giving up

static inline void preflight_begin(Preflight *p, double now) {
    *p = (Preflight){.started = now, .lastCallback = now};
}
static inline PreflightAction preflight_step(Preflight *p, double now, unsigned long callbacks, unsigned long signal, bool invalid) {
    if(invalid) return PREFLIGHT_BAD_BUFFERS;
    if(callbacks != p->callbacks) {
        p->callbacks = callbacks;
        p->lastCallback = now;
    }
    if(now - p->lastCallback > PREFLIGHT_TAP_DEAD_SECONDS) return PREFLIGHT_TAP_DEAD;
    if(signal >= PREFLIGHT_SIGNAL_CALLBACKS && signal != p->signal && now - p->started > PREFLIGHT_SETTLE) return PREFLIGHT_ENGAGE;
    if(now - p->started > PREFLIGHT_SILENT_LIMIT) return PREFLIGHT_NO_SIGNAL;
    p->signal = signal;
    return PREFLIGHT_WAIT;
}
#endif
