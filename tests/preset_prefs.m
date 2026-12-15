#import "../src/preset_prefs.h"
#include <assert.h>
#include <stdio.h>

int main(void) {
    @autoreleasepool {
        NSString *suite=[@"local.headphoner.prefs-test." stringByAppendingString:NSUUID.UUID.UUIDString];
        NSUserDefaults *d=[[NSUserDefaults alloc] initWithSuiteName:suite];
        NSDictionary *preset=@{@"name":@"My old headphones",@"settings":@"Preamp: -2 dB\n",@"mode":@(JACK_HIGH),@"file":@"old.txt"};
        NSArray *oldProfiles=@[@{},@{},preset];
        NSDictionary *custom=@{@"key":@2,@"mods":@(JP_COMMAND|JP_OPTION),@"label":@"⌥⌘D"};
        NSArray *oldShortcuts=@[@{},@NO,@{},custom];
        [d setObject:oldProfiles forKey:@"ProfilesV1"];
        [d setObject:oldShortcuts forKey:@"ShortcutsV1"];
        NSArray *profiles=JPStoredProfiles(d), *shortcuts=JPStoredShortcuts(d);
        assert(profiles.count==3 && [JPProfileRow(profiles,2) isEqual:preset]);
        assert([JPProfileRow(profiles,1)[@"name"] isEqual:@"Headphone 2"]);
        assert(!JPReadShortcut(shortcuts,1,NULL).set && jp_same_shortcut(JPReadShortcut(shortcuts,2,NULL),jp_default_shortcut(2)));
        NSString *label=nil;
        assert(jp_same_shortcut(JPReadShortcut(shortcuts,3,&label),(JPShortcut){true,2,JP_COMMAND|JP_OPTION}));
        assert([label isEqual:@"⌥⌘D"] && !JPReadShortcut(shortcuts,70,NULL).set);
        NSMutableArray *grown=[NSMutableArray array];
        for(unsigned i=0;i<71;i++) [grown addObject:@NO];
        grown[70]=custom;
        [d setObject:grown forKey:@"ShortcutsV2"];
        [d setObject:@[preset,@{}] forKey:@"ProfilesV2"];
        assert(JPStoredProfiles(d).count==2 && !JPReadShortcut(JPStoredShortcuts(d),3,NULL).set);
        assert(jp_same_shortcut(JPReadShortcut(JPStoredShortcuts(d),70,NULL),(JPShortcut){true,2,JP_COMMAND|JP_OPTION}));
        assert([[d arrayForKey:@"ProfilesV1"] isEqual:oldProfiles] && [[d arrayForKey:@"ShortcutsV1"] isEqual:oldShortcuts]);
        [d removePersistentDomainForName:suite];
        puts("PASS: sparse V1 migration, explicit clears, custom/high shortcuts and V2 precedence");
    }
}
