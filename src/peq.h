#ifndef HEADPHONER_PEQ_H
#define HEADPHONER_PEQ_H
#include <stdbool.h>
#include <stddef.h>
#define PEQ_MAX 32
#define JP_LEGACY_PRESET_COUNT 10

typedef enum { PEAK, LSHELF, HSHELF, LOWPASS, HIGHPASS, NOTCH, ALLPASS, BANDPASS } Filter;
typedef struct { Filter kind; double hz, db, q; } Band;
typedef struct { double preamp; size_t count; Band bands[PEQ_MAX]; } Profile;
typedef struct { float b0,b1,b2,a1,a2; } Coeff;
typedef struct { size_t count; float preamp; Coeff co[PEQ_MAX]; float z[2][PEQ_MAX][2]; } DSP;
typedef enum { SLOT_IMPORT, SLOT_UNAVAILABLE, SLOT_SELECT } SlotAction;
size_t peq_next_import_slot(const bool *ready, size_t count);
SlotAction peq_slot_action(bool ready, bool canPlay);
typedef enum { JACK_UNKNOWN, JACK_EMPTY, JACK_LOW, JACK_HIGH, JACK_OTHER } Jack;

bool peq_parse(const char *text, Profile *out, char *error, size_t cap);
bool peq_build(const Profile *profile, double rate, DSP *out, char *error, size_t cap);
void peq_frame(DSP *d, float *l, float *r);
Jack jack_mode(const char *s);
size_t peq_assignment_count(Jack mode, const Jack *bindings, size_t count);
bool peq_move_assignment(Jack mode, Jack *bindings, const bool *ready, size_t count,
                         size_t slot, const size_t *expected, size_t expected_count, Jack previous);
ptrdiff_t peq_choose(Jack jack, const Jack *bindings, const bool *ready, size_t count, ptrdiff_t manual, bool bypass);
#endif
