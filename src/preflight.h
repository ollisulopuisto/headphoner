#ifndef HEADPHONER_PREFLIGHT_H
#define HEADPHONER_PREFLIGHT_H
#include <stdbool.h>

// The unmuted preflight tap: EQ may only switch on once the tap has proved it
// hears signal that is still playing. Portable, so the wait rules can be tested
// without a Mac.
//
// A sound that has already stopped is not enough: the cut-over check runs 0.6 s
// after EQ engages, and with no live audio it bypasses and clears the armed
// flag. So engage needs signal on two ticks in a row, and sound heard only
// inside the settle window leaves the wait running for the next sound.
typedef enum { PREFLIGHT_WAIT, PREFLIGHT_ENGAGE, PREFLIGHT_TAP_DEAD, PREFLIGHT_BAD_BUFFERS } PreflightAction;
typedef struct {
    double started, lastCallback;
    unsigned long callbacks, signal;
    bool live;
} Preflight;

#define PREFLIGHT_SETTLE .25             // seconds the tap must run before EQ may engage
#define PREFLIGHT_SIGNAL_CALLBACKS 3     // callbacks carrying signal before EQ may engage
#define PREFLIGHT_TAP_DEAD_SECONDS 1.2   // seconds without a new callback: the tap is broken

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
    bool advanced = signal != p->signal, live = p->live && advanced;
    p->signal = signal;
    p->live = advanced;
    if(live && signal >= PREFLIGHT_SIGNAL_CALLBACKS && now - p->started > PREFLIGHT_SETTLE) return PREFLIGHT_ENGAGE;
    return PREFLIGHT_WAIT;
}
#endif
