#ifndef HEADPHONER_SHORTCUT_H
#define HEADPHONER_SHORTCUT_H
#include <stdbool.h>
#include <stdint.h>
#define JP_LEGACY_SHORTCUT_ACTIONS 11
// Carbon modifier bits, stable public ABI values.
#define JP_COMMAND 0x100u
#define JP_SHIFT 0x200u
#define JP_OPTION 0x800u
#define JP_CONTROL 0x1000u
#define JP_MODMASK (JP_COMMAND|JP_SHIFT|JP_OPTION|JP_CONTROL)
typedef struct { bool set; uint32_t key, modifiers; } JPShortcut;
static inline JPShortcut jp_default_shortcut(unsigned action) {
    static const uint32_t keys[JP_LEGACY_SHORTCUT_ACTIONS]={14,18,19,20,21,23,22,26,28,25,29};
    return action<JP_LEGACY_SHORTCUT_ACTIONS?(JPShortcut){true,keys[action],JP_CONTROL|JP_OPTION}:(JPShortcut){0};
}
static inline bool jp_valid_shortcut(JPShortcut s) {
    // No bare keys, modifier-only keys, or Escape; Escape cancels recording.
    return s.set && s.key<=127 && s.key!=53 && !(s.key>=54 && s.key<=63) &&
       !(s.modifiers&~JP_MODMASK) && (s.modifiers&(JP_COMMAND|JP_OPTION|JP_CONTROL));
}
static inline bool jp_same_shortcut(JPShortcut a,JPShortcut b) {
    return a.set && b.set && a.key==b.key && a.modifiers==b.modifiers;
}
static inline int jp_shortcut_conflict(const JPShortcut *all,unsigned count,unsigned action,JPShortcut candidate) {
    for(unsigned i=0;i<count;i++) if(i!=action && jp_same_shortcut(all[i],candidate)) return (int)i;
    return -1;
}
#endif
