#ifndef HEADPHONER_PRESET_PREFS_H
#define HEADPHONER_PRESET_PREFS_H
#import <Foundation/Foundation.h>
#include "peq.h"
#include "shortcut.h"

// V2 keeps the original numeric IDs. Leave V1 untouched for users rolling back.
static inline NSArray *JPStoredProfiles(NSUserDefaults *d) {
    return [d arrayForKey:@"ProfilesV2"]?:[d arrayForKey:@"ProfilesV1"];
}
static inline NSArray *JPStoredShortcuts(NSUserDefaults *d) {
    return [d arrayForKey:@"ShortcutsV2"]?:[d arrayForKey:@"ShortcutsV1"];
}
static inline NSString *JPDefaultPresetName(NSUInteger i) {
    return [NSString stringWithFormat:@"Headphone %lu",(unsigned long)i+1];
}
static inline NSMutableDictionary *JPProfileRow(NSArray *rows,NSUInteger i) {
    NSDictionary *row=(i<rows.count && [rows[i] isKindOfClass:NSDictionary.class])?rows[i]:@{};
    NSMutableDictionary *out=[row mutableCopy];
    if(![out[@"name"] isKindOfClass:NSString.class] || ![out[@"name"] length]) out[@"name"]=JPDefaultPresetName(i);
    if(![out[@"file"] isKindOfClass:NSString.class]) [out removeObjectForKey:@"file"];
    return out;
}
static inline JPShortcut JPReadShortcut(NSArray *rows,unsigned i,NSString **label) {
    if(label) *label=nil;
    JPShortcut result=jp_default_shortcut(i);
    if(i>=rows.count) return result;
    id row=rows[i];
    if([row isKindOfClass:NSNumber.class] && ![row boolValue]) return (JPShortcut){0};
    if(![row isKindOfClass:NSDictionary.class] || ![row[@"key"] isKindOfClass:NSNumber.class] || ![row[@"mods"] isKindOfClass:NSNumber.class]) return result;
    JPShortcut saved={true,[row[@"key"] unsignedIntValue],[row[@"mods"] unsignedIntValue]};
    if(!jp_valid_shortcut(saved)) return result;
    if(label && [row[@"label"] isKindOfClass:NSString.class]) *label=row[@"label"];
    return saved;
}
#endif
