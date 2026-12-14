#ifndef HEADPHONER_ROUTE_H
#define HEADPHONER_ROUTE_H
#include "peq.h"
#include <stdint.h>

typedef struct { uint32_t out; double hz; Jack jack; } RouteSnapshot;
typedef struct { RouteSnapshot candidate; double since; bool seen, stable; } RouteGate;
typedef enum { ROUTE_SAME, ROUTE_PENDING, ROUTE_STABLE } RouteResult;
static inline bool route_equal(RouteSnapshot a,RouteSnapshot b) {
    return a.out==b.out && a.hz==b.hz && a.jack==b.jack;
}
static inline void route_invalidate(RouteGate *g) { g->seen=false; g->stable=false; }
static inline RouteResult route_observe(RouteGate *g,RouteSnapshot current,double at) {
    if(!g->seen || !route_equal(g->candidate,current)) {
        g->seen=true; g->stable=false; g->candidate=current; g->since=at;
        return ROUTE_PENDING;
    }
    if(!g->stable && at-g->since>=.20) { g->stable=true; return ROUTE_STABLE; }
    return ROUTE_SAME;
}
static inline bool route_can_play(const RouteGate *g) {
    return g->seen && g->stable && g->candidate.out && g->candidate.hz>0 &&
        (g->candidate.jack==JACK_LOW || g->candidate.jack==JACK_HIGH);
}
static inline bool route_watchdog(bool running,bool sleeping) {return running && !sleeping;}
#endif
