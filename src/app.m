#import <AppKit/AppKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "engine.h"
#include "route.h"
#include "catalog.h"
#include "shortcut.h"
#import <Carbon/Carbon.h>
#ifdef JP_SPARKLE
#import <Sparkle/Sparkle.h>
#endif
#include <math.h>
#include <string.h>

static NSString *LabelFor(Jack j) {
    switch(j) {
        case JACK_EMPTY: return @"Unplugged";
        case JACK_LOW: return @"Low impedance";
        case JACK_HIGH: return @"High impedance";
        case JACK_OTHER: return @"Unsupported jack mode";
        default: return @"Waiting for jack reading";
    }
}
static NSTextField *Label(NSString *str, CGFloat size, NSFontWeight weight) {
    NSTextField *x=[NSTextField labelWithString:str];
    x.font=[NSFont systemFontOfSize:size weight:weight];
    return x;
}
static NSStackView *Stack(NSUserInterfaceLayoutOrientation axis, CGFloat spacing, NSArray<NSView *> *views) {
    NSStackView *x=[NSStackView stackViewWithViews:views]; x.orientation=axis; x.spacing=spacing;
    x.alignment=axis==NSUserInterfaceLayoutOrientationVertical ? NSLayoutAttributeLeading : NSLayoutAttributeCenterY;
    return x;
}
static NSButton *JPButton(NSString *s,id target,SEL a) {
    NSButton *b=[NSButton buttonWithTitle:s target:target action:a]; b.bezelStyle=NSBezelStyleRounded; return b;
}

@interface JackApp : NSObject <NSApplicationDelegate,NSTableViewDataSource,NSTableViewDelegate,NSSearchFieldDelegate
#ifdef JP_SPARKLE
, SPUUpdaterDelegate
#endif
>
- (void)hotAction:(unsigned)i pressed:(BOOL)pressed;
@end
static OSStatus JPHandleHotkey(EventHandlerCallRef next,EventRef ev,void *user) {
    (void)next;
    EventHotKeyID id={0};
    if(GetEventParameter(ev,kEventParamDirectObject,typeEventHotKeyID,NULL,sizeof id,NULL,&id)!=noErr || id.signature!=0x4a504551 || !id.id) return eventNotHandledErr;
    [(__bridge JackApp *)user hotAction:id.id-1 pressed:GetEventKind(ev)==kEventHotKeyPressed];
    return noErr;
}
@implementation JackApp {
    NSStatusItem *_item;
    NSWindow *_window;
    NSMenu *_menu;
    NSTextField *_headline,*_note;
    NSTextField *_name[PRESET_COUNT],*_info[PRESET_COUNT];
    NSButton *_start,*_choose[PRESET_COUNT],*_teach[PRESET_COUNT],*_forget[PRESET_COUNT],*_remove[PRESET_COUNT];
    NSMutableArray<NSMutableDictionary *> *_prefs;
    Profile _profiles[PRESET_COUNT];
    BOOL _ready[PRESET_COUNT];
    Jack _binding[PRESET_COUNT],_stable;
    RouteGate _route;
    BOOL _armed,_sleeping;
    int _manual,_active;
    AudioDeviceID _observedOutput;
    AudioObjectPropertyListenerBlock _routeWatch,_jackWatch;
    dispatch_queue_t _listenerQueue;
    unsigned _watchMask,_systemMask;
    BOOL _terminating;
    NSTimeInterval _started;
    unsigned long _priorCallbacks,_preflightSignal;
    NSTimeInterval _wetStarted;
    unsigned long _wetOutputAtStart;
    NSTimeInterval _lastCallback;
    NSString *_fault,*_badgeName;
    JPEngine *_engine;
    NSTimer *_fallback,*_settle,*_watchdog;
    NSTextField *_shortcutNote,*_keyView[JP_SHORTCUT_ACTIONS];
    NSButton *_keyEdit[JP_SHORTCUT_ACTIONS],*_keyClear[JP_SHORTCUT_ACTIONS];
    NSString *_shortcutLabels[JP_SHORTCUT_ACTIONS];
    JPShortcut _shortcuts[JP_SHORTCUT_ACTIONS];
    EventHotKeyRef _hot[JP_SHORTCUT_ACTIONS];
    EventHandlerRef _hotHandler;
    BOOL _held[JP_SHORTCUT_ACTIONS],_hotError[JP_SHORTCUT_ACTIONS];
    NSInteger _recording;
    id _recordMonitor;
    Catalog _catalog;
    BOOL _catalogLoaded;
    NSInteger _importSlot;
    NSWindow *_pasteWindow;
    NSTextView *_pasteView;
    NSWindow *_searchWindow;
    NSSearchField *_searchField;
    NSTableView *_searchTable;
    NSMutableArray<NSNumber *> *_searchRows;
#ifdef JP_SPARKLE
    SPUStandardUpdaterController *_updates;
    BOOL _updateAuthorized, _installingUpdate;
#endif
}
- (void)loadPrefs {
    NSUserDefaults *d=NSUserDefaults.standardUserDefaults;
    NSArray *saved=[d arrayForKey:@"ProfilesV1"];
    _prefs=[NSMutableArray array];
    for(int i=0;i<PRESET_COUNT;i++) {
        NSDictionary *row=(i<(int)saved.count && [saved[i] isKindOfClass:NSDictionary.class])?saved[i]:@{};
        NSMutableDictionary *v=[row mutableCopy]; [_prefs addObject:v];
        if(![v[@"name"] isKindOfClass:NSString.class] || ![v[@"name"] length]) v[@"name"]=[NSString stringWithFormat:@"Headphone %d",i+1];
        if(![v[@"file"] isKindOfClass:NSString.class]) [v removeObjectForKey:@"file"];
        NSString *text=[v[@"settings"] isKindOfClass:NSString.class]?v[@"settings"]:nil;
        _ready[i]=text && peq_parse(text.UTF8String,&_profiles[i],NULL,0);
        NSInteger b=[v[@"mode"] isKindOfClass:NSNumber.class]?[v[@"mode"] integerValue]:0;
        _binding[i]=(b==JACK_LOW || b==JACK_HIGH)?(Jack)b:JACK_UNKNOWN;
    }
}
- (void)save { [NSUserDefaults.standardUserDefaults setObject:_prefs forKey:@"ProfilesV1"]; }
- (void)showWindow:(id)sender { (void)sender; [NSApp activateIgnoringOtherApps:YES]; [_window makeKeyAndOrderFront:nil]; }
- (void)applicationDidFinishLaunching:(NSNotification *)n {
    (void)n;
    _engine=[JPEngine new]; _manual=_active=-1;
    [self loadPrefs]; [self buildWindow]; [self initializeShortcuts];
    _item=[NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    _item.button.title=@""; _item.button.imagePosition=NSImageOnly;
    _menu=[NSMenu new]; _menu.autoenablesItems=NO; _item.menu=_menu;
    [self refresh];
    _fallback=[NSTimer timerWithTimeInterval:2.0 target:self selector:@selector(fallback:) userInfo:nil repeats:YES];
    _fallback.tolerance=.25;
    [NSRunLoop.mainRunLoop addTimer:_fallback forMode:NSRunLoopCommonModes];
    NSNotificationCenter *ws=NSWorkspace.sharedWorkspace.notificationCenter;
    [ws addObserver:self selector:@selector(willSleep:) name:NSWorkspaceWillSleepNotification object:nil];
    [ws addObserver:self selector:@selector(didWake:) name:NSWorkspaceDidWakeNotification object:nil];
    _listenerQueue=dispatch_queue_create("local.headphoner.route-listeners",DISPATCH_QUEUE_SERIAL);
    __weak JackApp *weakSelf=self;
    _routeWatch=^(UInt32 n,const AudioObjectPropertyAddress *events){
        (void)n; (void)events;
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf observeRoute]; });
    };
    _jackWatch=^(UInt32 n,const AudioObjectPropertyAddress *events){
        BOOL jackEvent=NO;
        for(UInt32 i=0;i<n;i++) if(events[i].mSelector==kAudioDevicePropertyJackIsConnected || events[i].mSelector==kAudioDevicePropertyDataSource) { jackEvent=YES; break; }
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf routeEvent:jackEvent]; });
    };
    [self watchSystem:YES]; [self observeRoute]; [self showWindow:nil];
}
- (void)watchSystem:(BOOL)add {
    AudioObjectPropertySelector props[]={kAudioHardwarePropertyDefaultOutputDevice,kAudioHardwarePropertyDevices};
    for(unsigned i=0;i<2;i++) {
        AudioObjectPropertyAddress a={props[i],kAudioObjectPropertyScopeGlobal,kAudioObjectPropertyElementMain};
        if(add) {
            if(AudioObjectAddPropertyListenerBlock(kAudioObjectSystemObject,&a,_listenerQueue,_routeWatch)==noErr) _systemMask|=1u<<i;
        } else if(_systemMask&(1u<<i)) AudioObjectRemovePropertyListenerBlock(kAudioObjectSystemObject,&a,_listenerQueue,_routeWatch);
    }
    if(!add) _systemMask=0;
}
- (void)watchOutput:(AudioDeviceID)output add:(BOOL)add {
    if(!output || !_jackWatch) return;
    AudioObjectPropertySelector props[]={kAudioDevicePropertyJackIsConnected,kAudioDevicePropertyDataSource,kAudioDevicePropertyNominalSampleRate,kAudioDevicePropertyDeviceIsAlive};
    for(unsigned i=0;i<4;i++) {
        AudioObjectPropertyAddress a={props[i],i<2?kAudioObjectPropertyScopeOutput:kAudioObjectPropertyScopeGlobal,kAudioObjectPropertyElementMain};
        if(add) {
            if(AudioObjectHasProperty(output,&a) && AudioObjectAddPropertyListenerBlock(output,&a,_listenerQueue,_jackWatch)==noErr) _watchMask|=1u<<i;
        } else if(_watchMask&(1u<<i)) AudioObjectRemovePropertyListenerBlock(output,&a,_listenerQueue,_jackWatch);
    }
    if(!add) _watchMask=0;
}
- (void)routeEvent:(BOOL)jackEvent {
    if(_sleeping || _terminating)return;
    // Invalidate even if the bucket stayed the same: this may be another pair.
    // Repeated HAL notifications while settling are coalesced by RouteGate.
    if(jackEvent && _route.stable) route_invalidate(&_route);
    [self observeRoute];
}
- (void)fallback:(NSTimer *)timer {
    (void)timer;
    [self observeRoute];
    if(!_sleeping) [self updateStatusIcon];
}
- (void)settle:(NSTimer *)timer { (void)timer; _settle=nil; [self observeRoute]; }
- (void)observeRoute {
    if(_sleeping || _terminating)return;
#ifdef JP_SPARKLE
    if(_installingUpdate)return;
#endif
    AudioDeviceID output=JPDefaultOutput();
    if(output!=_observedOutput) {
        [self watchOutput:_observedOutput add:NO]; _observedOutput=output;
        [self watchOutput:output add:YES];
        JPDebug("route output=%u, listener mask=0x%x",output,_watchMask);
    }
    BOOL builtin=JPBuiltinOutput(output);
    if(builtin) {
        AudioObjectPropertyAddress aliveAddress={kAudioDevicePropertyDeviceIsAlive,kAudioObjectPropertyScopeGlobal,kAudioObjectPropertyElementMain};
        UInt32 alive=0, size=sizeof alive;
        if(AudioObjectHasProperty(output,&aliveAddress) &&
           (AudioObjectGetPropertyData(output,&aliveAddress,0,NULL,&size,&alive)!=noErr || !alive)) builtin=NO;
    }
    double rate=builtin?JPSampleRate(output):0;
    RouteSnapshot current={output,isfinite(rate) && rate>0?rate:0,builtin?jack_mode(JPJackMode().UTF8String):JACK_UNKNOWN};
    double now=NSProcessInfo.processInfo.systemUptime;
    RouteResult result=route_observe(&_route,current,now);
    if(result==ROUTE_PENDING) {
        [_settle invalidate]; _settle=nil;
        _stable=JACK_UNKNOWN; _manual=-1; [self stopAudio];
        JPDebug("route settling: output=%u rate=%.0f jack=%s",output,current.hz,LabelFor(current.jack).UTF8String);
        [self refresh];
    } else if(result==ROUTE_STABLE) {
        [_settle invalidate]; _settle=nil;
        _stable=current.jack; [self evaluate];
    }
    if(!_route.stable && !_settle) {
        double remaining=fmax(.015,.215-(now-_route.since));
        _settle=[NSTimer timerWithTimeInterval:remaining target:self selector:@selector(settle:) userInfo:nil repeats:NO];
        [NSRunLoop.mainRunLoop addTimer:_settle forMode:NSRunLoopCommonModes];
    }
}
- (void)buildWindow {
    _window=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,587,505)
       styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskMiniaturizable backing:NSBackingStoreBuffered defer:NO];
    _window.title=@"Headphoner · Manage presets"; _window.releasedWhenClosed=NO; [_window center];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(windowResigned:) name:NSWindowDidResignKeyNotification object:_window];
    NSView *root=_window.contentView;
    _headline=Label(@"Waiting for jack reading",13,NSFontWeightSemibold);
    _note=Label(@"",11,NSFontWeightRegular); _note.textColor=NSColor.secondaryLabelColor;
    _note.lineBreakMode=NSLineBreakByTruncatingTail; [_note.widthAnchor constraintEqualToConstant:550].active=YES;
    _start=JPButton(@"Enable EQ",self,@selector(toggle:)); [_start.widthAnchor constraintGreaterThanOrEqualToConstant:92].active=YES;
    [_headline.widthAnchor constraintLessThanOrEqualToConstant:439].active=YES; _headline.lineBreakMode=NSLineBreakByTruncatingTail;
    NSMutableArray<NSView *> *controls=[NSMutableArray arrayWithArray:@[_start,_headline]];
#ifdef JP_SPARKLE
    NSButton *check=JPButton(@"Check for Updates…",self,@selector(checkForUpdates:));
    check.controlSize=NSControlSizeSmall;
    [_headline.widthAnchor constraintLessThanOrEqualToConstant:270].active=YES;
    [controls addObject:check];
#endif
    NSStackView *status=Stack(NSUserInterfaceLayoutOrientationHorizontal,8,controls);
    for(NSView *v in @[status,_note]) { v.translatesAutoresizingMaskIntoConstraints=NO; [root addSubview:v]; }
    NSTabView *tabs=[NSTabView new]; tabs.translatesAutoresizingMaskIntoConstraints=NO; [root addSubview:tabs];
    [NSLayoutConstraint activateConstraints:@[[status.topAnchor constraintEqualToAnchor:root.topAnchor constant:9],[status.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:16],
      [_note.topAnchor constraintEqualToAnchor:status.bottomAnchor constant:2],[_note.leadingAnchor constraintEqualToAnchor:status.leadingAnchor],
      [tabs.topAnchor constraintEqualToAnchor:_note.bottomAnchor constant:5],[tabs.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:9],
      [tabs.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-9],[tabs.bottomAnchor constraintEqualToAnchor:root.bottomAnchor constant:-9]]];
    NSView *presets=[NSView new],*keys=[NSView new];
    NSTabViewItem *pi=[[NSTabViewItem alloc] initWithIdentifier:@"presets"]; pi.label=@"Presets"; pi.view=presets; [tabs addTabViewItem:pi];
    NSTabViewItem *ki=[[NSTabViewItem alloc] initWithIdentifier:@"shortcuts"]; ki.label=@"Shortcuts"; ki.view=keys; [tabs addTabViewItem:ki];
    NSMutableArray *rows=[NSMutableArray array],*bindings=[NSMutableArray array];
    for(int i=0;i<PRESET_COUNT;i++) {
        NSTextField *num=Label([NSString stringWithFormat:@"%d",i+1],11,NSFontWeightSemibold); num.alignment=NSTextAlignmentRight;
        [num.widthAnchor constraintEqualToConstant:18].active=YES;
        _name[i]=[NSTextField textFieldWithString:_prefs[i][@"name"]];
        _name[i].target=self; _name[i].action=@selector(rename:); _name[i].tag=i;
        _name[i].controlSize=NSControlSizeSmall; _name[i].font=[NSFont systemFontOfSize:11 weight:NSFontWeightSemibold];
        [_name[i].widthAnchor constraintEqualToConstant:110].active=YES;
        NSButton *imp=JPButton(@"Import…",self,@selector(importMenu:)); imp.tag=i;
        _choose[i]=JPButton(@"Use",self,@selector(choose:)); _choose[i].tag=i;
        _teach[i]=JPButton(@"Teach",self,@selector(teach:)); _teach[i].tag=i;
        _forget[i]=JPButton(@"Forget",self,@selector(forget:)); _forget[i].tag=i;
        _remove[i]=JPButton(@"Remove",self,@selector(removePreset:)); _remove[i].tag=i;
        for(NSButton *b in @[imp,_choose[i],_teach[i],_forget[i],_remove[i]]) { b.controlSize=NSControlSizeSmall; b.font=[NSFont systemFontOfSize:11]; }
        _info[i]=Label(@"No PEQ file",10,NSFontWeightRegular);
        _info[i].textColor=NSColor.secondaryLabelColor; _info[i].lineBreakMode=NSLineBreakByTruncatingMiddle;
        [_info[i].widthAnchor constraintEqualToConstant:84].active=YES;
        [rows addObject:Stack(NSUserInterfaceLayoutOrientationHorizontal,4,@[num,_name[i],imp,_choose[i],_teach[i],_forget[i],_remove[i],_info[i]])];
    }
    NSTextField *foot=Label(@"Only a unique taught match auto-switches. Otherwise pick a preset or stay in bypass.",10,NSFontWeightRegular);
    foot.textColor=NSColor.secondaryLabelColor; [rows addObject:foot];
    _shortcutNote=Label(@"Choose Edit or Clear to change a binding.",11,NSFontWeightRegular);
    _shortcutNote.textColor=NSColor.secondaryLabelColor; [bindings addObject:_shortcutNote];
    for(unsigned i=0;i<JP_SHORTCUT_ACTIONS;i++) {
        NSTextField *label=Label(i?[NSString stringWithFormat:@"Preset %u",i]:@"Toggle EQ",11,NSFontWeightSemibold);
        [label.widthAnchor constraintEqualToConstant:83].active=YES;
        _keyView[i]=Label(@"",11,NSFontWeightRegular); [_keyView[i].widthAnchor constraintEqualToConstant:146].active=YES;
        _keyEdit[i]=JPButton(@"Edit",self,@selector(editShortcut:)); _keyEdit[i].tag=i; _keyEdit[i].controlSize=NSControlSizeSmall;
        [_keyEdit[i].widthAnchor constraintEqualToConstant:55].active=YES;
        _keyClear[i]=JPButton(@"Clear",self,@selector(clearShortcut:)); _keyClear[i].tag=i; _keyClear[i].controlSize=NSControlSizeSmall;
        [bindings addObject:Stack(NSUserInterfaceLayoutOrientationHorizontal,7,@[label,_keyView[i],_keyEdit[i],_keyClear[i]])];
    }
    NSStackView *ps=Stack(NSUserInterfaceLayoutOrientationVertical,5,rows),*ks=Stack(NSUserInterfaceLayoutOrientationVertical,4,bindings);
    [presets addSubview:ps]; [keys addSubview:ks];
    for(NSStackView *stack in @[ps,ks]) {
        stack.translatesAutoresizingMaskIntoConstraints=NO;
        [NSLayoutConstraint activateConstraints:@[[stack.topAnchor constraintEqualToAnchor:stack.superview.topAnchor constant:13],
          [stack.leadingAnchor constraintEqualToAnchor:stack.superview.leadingAnchor constant:12]]];
    }
}
#ifdef JP_SPARKLE
- (void)checkForUpdates:(id)sender {
    if(_terminating || _installingUpdate)return;
    if(!_updates) {
        _updates=[[SPUStandardUpdaterController alloc] initWithStartingUpdater:NO updaterDelegate:self userDriverDelegate:nil];
        [_updates startUpdater];
    }
    if(!_updates.updater.canCheckForUpdates || _updates.updater.sessionInProgress)return;
    _updateAuthorized=YES;
    [_updates checkForUpdates:sender]; // Sparkle asks its delegate asynchronously.
}
- (BOOL)updater:(SPUUpdater *)updater mayPerformUpdateCheck:(SPUUpdateCheck)check error:(NSError **)error {
    (void)updater;
    if(_updateAuthorized && check==SPUUpdateCheckUpdates) { _updateAuthorized=NO; return YES; }
    if(error) *error=[NSError errorWithDomain:@"Headphoner.ManualUpdates" code:1 userInfo:@{NSLocalizedDescriptionKey:@"Updates are checked only when requested."}];
    return NO;
}
- (void)updater:(SPUUpdater *)updater willInstallUpdate:(SUAppcastItem *)item {
    (void)updater; (void)item;
    _installingUpdate=YES; _armed=NO; _manual=-1;
    [self stopAudio]; [self refresh];
}
- (void)updater:(SPUUpdater *)updater didFinishUpdateCycleForUpdateCheck:(SPUUpdateCheck)check error:(NSError *)error {
    (void)updater; (void)check;
    _updateAuthorized=NO;
    if(error && _installingUpdate) { _installingUpdate=NO; [self observeRoute]; }
}
#endif
- (void)initializeShortcuts {
    _recording=-1;
    NSArray *saved=[NSUserDefaults.standardUserDefaults arrayForKey:@"ShortcutsV1"];
    for(unsigned i=0;i<JP_SHORTCUT_ACTIONS;i++) {
        _shortcuts[i]=jp_default_shortcut(i);
        if(i>=saved.count) continue;
        id row=saved[i];
        if([row isKindOfClass:NSNumber.class] && ![row boolValue]) { _shortcuts[i]=(JPShortcut){0}; continue; }
        if(![row isKindOfClass:NSDictionary.class] || ![row[@"key"] isKindOfClass:NSNumber.class] || ![row[@"mods"] isKindOfClass:NSNumber.class]) continue;
        JPShortcut h={true,[row[@"key"] unsignedIntValue],[row[@"mods"] unsignedIntValue]};
        if(jp_valid_shortcut(h)) _shortcuts[i]=h;
        if([row[@"label"] isKindOfClass:NSString.class]) _shortcutLabels[i]=row[@"label"];
    }
    EventTypeSpec types[]={{kEventClassKeyboard,kEventHotKeyPressed},{kEventClassKeyboard,kEventHotKeyReleased}};
    OSStatus s=InstallEventHandler(GetApplicationEventTarget(),JPHandleHotkey,2,types,(__bridge void *)self,&_hotHandler);
    if(s) JPDebug("hotkey handler failed: %d",(int)s);
    [self syncShortcuts];
}
- (void)saveShortcuts {
    NSMutableArray *out=[NSMutableArray array];
    for(unsigned i=0;i<JP_SHORTCUT_ACTIONS;i++) {
        JPShortcut h=_shortcuts[i];
        if(!h.set) { [out addObject:@NO]; continue; }
        [out addObject:@{@"key":@(h.key),@"mods":@(h.modifiers),@"label":_shortcutLabels[i]?:@""}];
    }
    [NSUserDefaults.standardUserDefaults setObject:out forKey:@"ShortcutsV1"];
}
- (void)dropShortcut:(unsigned)i {
    if(_hot[i]) { UnregisterEventHotKey(_hot[i]); _hot[i]=NULL; }
    _held[i]=NO;
}
- (OSStatus)registerShortcut:(unsigned)i value:(JPShortcut)h target:(EventHotKeyRef *)target {
    if(!_hotHandler) return eventNotHandledErr;
    EventHotKeyID key={0x4a504551,i+1};
    return RegisterEventHotKey(h.key,h.modifiers,key,GetApplicationEventTarget(),kEventHotKeyExclusive,target);
}
- (void)syncShortcuts {
    for(unsigned i=0;i<JP_SHORTCUT_ACTIONS;i++) {
        if(_recording>=0 || !_shortcuts[i].set || (i && !_ready[i-1])) { [self dropShortcut:i]; continue; }
        if(_hot[i]) continue;
        if(jp_shortcut_conflict(_shortcuts,i,_shortcuts[i])>=0) { _hotError[i]=YES; continue; }
        _hotError[i]=[self registerShortcut:i value:_shortcuts[i] target:&_hot[i]]!=noErr;
    }
    [self refreshShortcuts];
}
- (void)hotAction:(unsigned)i pressed:(BOOL)pressed {
    if(i>=JP_SHORTCUT_ACTIONS || _terminating || _sleeping)return;
    if(!pressed) { _held[i]=NO; return; }
    if(_held[i] || _recording>=0)return;
    _held[i]=YES;
    if(i==0) [self toggle:nil]; else [self selectSlot:i-1];
}
- (NSString *)shortcutLabel:(unsigned)i {
    JPShortcut h=_shortcuts[i]; if(!h.set)return @"Not set";
    if(_shortcutLabels[i].length)return _shortcutLabels[i];
    if(jp_same_shortcut(h,jp_default_shortcut(i))) return [NSString stringWithFormat:@"⌃⌥%@",i==0?@"E":[NSString stringWithFormat:@"%u",i%10]];
    return [NSString stringWithFormat:@"Hardware key %u",h.key];
}
- (void)refreshShortcuts {
    for(unsigned i=0;i<JP_SHORTCUT_ACTIONS;i++) {
        NSString *label=[self shortcutLabel:i];
        if((NSInteger)i==_recording)label=@"Press shortcut…";
        else if(_shortcuts[i].set && i && !_ready[i-1]) label=[label stringByAppendingString:@" · empty"];
        else if(_shortcuts[i].set && _hotError[i]) label=[label stringByAppendingString:@" · unavailable"];
        _keyView[i].stringValue=label;
        _keyEdit[i].title=(NSInteger)i==_recording?@"Cancel":@"Edit";
        _keyClear[i].enabled=_shortcuts[i].set;
    }
}
- (void)finishRecording {
    if(_recordMonitor) { [NSEvent removeMonitor:_recordMonitor]; _recordMonitor=nil; }
    _recording=-1; _shortcutNote.stringValue=@"Choose Edit or Clear to change a binding."; [self syncShortcuts];
}
- (void)windowResigned:(NSNotification *)n { (void)n; if(_recording>=0) [self finishRecording]; }
- (void)clearShortcut:(NSButton *)sender {
    unsigned i=(unsigned)sender.tag; if(i>=JP_SHORTCUT_ACTIONS)return;
    [self dropShortcut:i]; _shortcuts[i]=(JPShortcut){0}; _shortcutLabels[i]=nil; _hotError[i]=NO;
    [self saveShortcuts]; [self finishRecording];
}
- (void)editShortcut:(NSButton *)sender {
    NSInteger action=sender.tag; if(action<0 || action>=JP_SHORTCUT_ACTIONS)return;
    if(_recording==action) { [self finishRecording]; return; }
    [self finishRecording]; _recording=action; [self syncShortcuts];
    _shortcutNote.stringValue=@"Press a key combination. Escape cancels.";
    __weak JackApp *weakSelf=self;
    _recordMonitor=[NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^NSEvent *(NSEvent *event){
        JackApp *owner=weakSelf;
        if(!owner || owner->_recording<0 || event.window!=owner->_window)return event;
        if(!event.isARepeat)[owner recordShortcut:event];
        return nil;
    }];
}
- (void)recordShortcut:(NSEvent *)event {
    if(event.keyCode==53) { _shortcutNote.stringValue=@"Choose Edit or Clear to change a binding."; [self finishRecording]; return; }
    NSEventModifierFlags flags=event.modifierFlags;
    uint32_t mods=(flags&NSEventModifierFlagControl?JP_CONTROL:0)|(flags&NSEventModifierFlagOption?JP_OPTION:0)|(flags&NSEventModifierFlagShift?JP_SHIFT:0)|(flags&NSEventModifierFlagCommand?JP_COMMAND:0);
    unsigned i=(unsigned)_recording;
    JPShortcut candidate={true,event.keyCode,mods};
    if((flags&NSEventModifierFlagFunction) && event.keyCode==63) { _shortcutNote.stringValue=@"Use Control, Option, Command or Shift rather than Fn."; return; }
    if(!jp_valid_shortcut(candidate)) { _shortcutNote.stringValue=@"Use a key with Control, Option or Command. Escape cancels."; return; }
    if(jp_shortcut_conflict(_shortcuts,i,candidate)>=0) { _shortcutNote.stringValue=@"That shortcut is assigned to another action in Headphoner."; return; }
    EventHotKeyRef trial=NULL;
    if([self registerShortcut:i value:candidate target:&trial]!=noErr) { _shortcutNote.stringValue=@"That shortcut is unavailable. The previous binding is unchanged."; return; }
    UnregisterEventHotKey(trial);
    NSString *raw=event.charactersIgnoringModifiers.uppercaseString;
    if(!raw.length || [raw rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location!=NSNotFound ||
       ([raw characterAtIndex:0]>=0xf700 && [raw characterAtIndex:0]<=0xf8ff)) raw=[NSString stringWithFormat:@"Key %u",candidate.key];
    _shortcutLabels[i]=[NSString stringWithFormat:@"%@%@%@%@%@",mods&JP_CONTROL?@"⌃":@"",mods&JP_OPTION?@"⌥":@"",mods&JP_SHIFT?@"⇧":@"",mods&JP_COMMAND?@"⌘":@"",raw];
    _shortcuts[i]=candidate; [self saveShortcuts]; [self finishRecording];
}
- (void)rename:(NSTextField *)v {
    NSInteger i=v.tag; if(i<0 || i>=PRESET_COUNT)return;
    NSString *s=[v.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if(!s.length) s=[NSString stringWithFormat:@"Headphone %ld",(long)i+1];
    if(s.length>28) s=[s substringToIndex:NSMaxRange([s rangeOfComposedCharacterSequenceAtIndex:27])];
    _prefs[i][@"name"]=s; v.stringValue=s;
    [self save]; [self refresh];
}
- (void)importFile:(NSButton *)sender { [self importSlot:sender.tag useOnSuccess:NO]; }
- (void)importMenu:(NSButton *)sender {
    NSInteger i=sender.tag;
    if(i<0 || i>=PRESET_COUNT) return;
    NSMenu *m=[NSMenu new];
    for(NSString *title in @[@"Import File…",@"Paste Text…",@"Search Catalog…"]) {
        NSMenuItem *item=[m addItemWithTitle:title action:@selector(importAction:) keyEquivalent:@""];
        item.target=self; item.tag=i;
    }
    [m popUpMenuPositioningItem:nil atLocation:NSMakePoint(0,sender.bounds.size.height+4) inView:sender];
}
- (void)importAction:(NSMenuItem *)item {
    NSInteger i=item.tag;
    if(i<0 || i>=PRESET_COUNT) return;
    NSUInteger pick=(NSUInteger)[item.menu indexOfItem:item];
    if(pick==0) [self importSlot:i useOnSuccess:NO];
    else if(pick==1) [self showPaste:i];
    else [self showSearch:i];
}
- (BOOL)importText:(NSString *)text source:(NSString *)source slot:(NSInteger)i useOnSuccess:(BOOL)useOnSuccess {
    if(i<0 || i>=PRESET_COUNT) return NO;
    Profile q; char why[250];
    if(!peq_parse(text.UTF8String,&q,why,sizeof why)) {
        NSAlert *a=[NSAlert new]; a.messageText=@"Could not import that PEQ text"; a.informativeText=@(why);
        [a beginSheetModalForWindow:_window completionHandler:nil]; return NO;
    }
    BOOL wasReady=_ready[i];
    _profiles[i]=q; _ready[i]=YES; _prefs[i][@"settings"]=text; _prefs[i][@"file"]=source;
    if(wasReady) { _binding[i]=JACK_UNKNOWN; [_prefs[i] removeObjectForKey:@"mode"]; }
    if(_active==i) { [self stopAudio]; _manual=-1; }
    [self save]; [self syncShortcuts];
    if(useOnSuccess && [self canPlayPreset]) [self selectSlot:i];
    else [self evaluate];
    return YES;
}
- (void)importSlot:(NSInteger)i useOnSuccess:(BOOL)useOnSuccess {
    if(i<0 || i>=PRESET_COUNT) return;
    if(useOnSuccess) [self showWindow:nil];
    NSOpenPanel *p=[NSOpenPanel openPanel]; p.canChooseDirectories=NO; p.allowsMultipleSelection=NO;
    p.prompt=@"Import"; p.message=@"Choose a local Equalizer APO / AutoEq parametric EQ text file.";
    [p beginSheetModalForWindow:_window completionHandler:^(NSModalResponse r){
       if(r!=NSModalResponseOK) return;
       NSURL *url=p.URL; NSError *e=nil; NSNumber *size=nil;
       [url getResourceValue:&size forKey:NSURLFileSizeKey error:&e];
       NSData *data=size && size.unsignedLongLongValue<=131072?[NSData dataWithContentsOfURL:url options:0 error:&e]:nil;
       NSString *text=data && data.length && !memchr(data.bytes,0,data.length)?[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding]:nil;
       if(!text) {
           NSAlert *a=[NSAlert new]; a.messageText=@"Could not import that PEQ file"; a.informativeText=@"Choose a UTF-8 text file under 128 KB.";
           [a beginSheetModalForWindow:self->_window completionHandler:nil]; return;
       }
       [self importText:text source:url.lastPathComponent?:@"PEQ" slot:i useOnSuccess:useOnSuccess];
    }];
}
- (void)showPaste:(NSInteger)i {
    if(!_pasteWindow) {
        _pasteWindow=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,480,340)
           styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
        _pasteWindow.releasedWhenClosed=NO;
        NSScrollView *scroll=[NSScrollView new]; scroll.hasVerticalScroller=YES;
        _pasteView=[NSTextView new]; _pasteView.font=[NSFont fontWithName:@"Menlo" size:11]?:[NSFont systemFontOfSize:11];
        scroll.documentView=_pasteView;
        NSButton *ok=JPButton(@"Import",self,@selector(pasteImport:));
        NSButton *cancel=JPButton(@"Cancel",self,@selector(pasteCancel:));
        NSTextField *hint=Label(@"Paste Equalizer APO / AutoEq parametric EQ text (Preamp: and Filter n: lines).",11,NSFontWeightRegular);
        hint.textColor=NSColor.secondaryLabelColor; hint.lineBreakMode=NSLineBreakByTruncatingTail;
        NSStackView *buttons=Stack(NSUserInterfaceLayoutOrientationHorizontal,8,@[cancel,ok]);
        NSView *root=_pasteWindow.contentView;
        for(NSView *v in @[hint,scroll,buttons]) { v.translatesAutoresizingMaskIntoConstraints=NO; [root addSubview:v]; }
        [NSLayoutConstraint activateConstraints:@[
          [hint.topAnchor constraintEqualToAnchor:root.topAnchor constant:12],[hint.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:14],
          [hint.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-14],
          [scroll.topAnchor constraintEqualToAnchor:hint.bottomAnchor constant:8],[scroll.leadingAnchor constraintEqualToAnchor:hint.leadingAnchor],
          [scroll.trailingAnchor constraintEqualToAnchor:hint.trailingAnchor],[scroll.bottomAnchor constraintEqualToAnchor:buttons.topAnchor constant:-10],
          [buttons.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-14],[buttons.bottomAnchor constraintEqualToAnchor:root.bottomAnchor constant:-12]]];
    }
    _importSlot=i;
    _pasteWindow.title=[NSString stringWithFormat:@"Paste PEQ text into preset %ld",(long)i+1];
    [NSApp activateIgnoringOtherApps:YES]; [_pasteWindow makeKeyAndOrderFront:nil]; [_pasteWindow makeFirstResponder:_pasteView];
}
- (void)pasteCancel:(id)sender { (void)sender; [_pasteWindow close]; }
- (void)pasteImport:(id)sender {
    (void)sender;
    NSInteger i=_importSlot;
    if(i<0 || i>=PRESET_COUNT) return;
    if([self importText:_pasteView.string source:@"Pasted PEQ text" slot:i useOnSuccess:NO]) [_pasteWindow close];
}
- (void)showSearch:(NSInteger)i {
    if(!_searchWindow) {
        _searchWindow=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,520,380)
           styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
        _searchWindow.releasedWhenClosed=NO;
        _searchField=[NSSearchField new]; _searchField.delegate=self;
        NSScrollView *scroll=[NSScrollView new]; scroll.hasVerticalScroller=YES;
        NSTableColumn *col=[[NSTableColumn alloc] initWithIdentifier:@"eq"]; col.resizingMask=NSTableColumnAutoresizingMask;
        _searchTable=[NSTableView new]; [_searchTable addTableColumn:col];
        _searchTable.dataSource=self; _searchTable.delegate=self;
        _searchTable.target=self; _searchTable.doubleAction=@selector(searchImport:);
        _searchTable.headerView=nil; _searchTable.usesAutomaticRowHeights=YES;
        scroll.documentView=_searchTable;
        _searchRows=[NSMutableArray array];
        NSButton *ok=JPButton(@"Import",self,@selector(searchImport:));
        NSButton *cancel=JPButton(@"Cancel",self,@selector(searchCancel:));
        NSTextField *hint=Label(@"Type a headphone name. EQ data: OPRA (opra.roon.app), CC BY-SA 4.0; entries credit their measurement source.",11,NSFontWeightRegular);
        hint.textColor=NSColor.secondaryLabelColor; hint.lineBreakMode=NSLineBreakByTruncatingTail;
        NSStackView *buttons=Stack(NSUserInterfaceLayoutOrientationHorizontal,8,@[cancel,ok]);
        NSView *root=_searchWindow.contentView;
        for(NSView *v in @[hint,_searchField,scroll,buttons]) { v.translatesAutoresizingMaskIntoConstraints=NO; [root addSubview:v]; }
        [NSLayoutConstraint activateConstraints:@[
          [hint.topAnchor constraintEqualToAnchor:root.topAnchor constant:12],[hint.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:14],
          [hint.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-14],
          [_searchField.topAnchor constraintEqualToAnchor:hint.bottomAnchor constant:8],[_searchField.leadingAnchor constraintEqualToAnchor:hint.leadingAnchor],
          [_searchField.trailingAnchor constraintEqualToAnchor:hint.trailingAnchor],
          [scroll.topAnchor constraintEqualToAnchor:_searchField.bottomAnchor constant:8],[scroll.leadingAnchor constraintEqualToAnchor:hint.leadingAnchor],
          [scroll.trailingAnchor constraintEqualToAnchor:hint.trailingAnchor],[scroll.bottomAnchor constraintEqualToAnchor:buttons.topAnchor constant:-10],
          [buttons.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-14],[buttons.bottomAnchor constraintEqualToAnchor:root.bottomAnchor constant:-12]]];
    }
    if(!_catalogLoaded) {
        NSString *path=[NSBundle.mainBundle pathForResource:@"opra-catalog" ofType:@"txt"];
        if(!path || !catalog_load(path.UTF8String,&_catalog)) {
            NSAlert *a=[NSAlert new]; a.messageText=@"The bundled EQ catalog could not be loaded.";
            a.informativeText=@"Rebuild the app, or use Import File or Paste Text instead.";
            [a beginSheetModalForWindow:_window completionHandler:nil]; return;
        }
        _catalogLoaded=YES;
    }
    _importSlot=i;
    _searchWindow.title=[NSString stringWithFormat:@"Find a headphone EQ for preset %ld",(long)i+1];
    [self runSearch];
    [NSApp activateIgnoringOtherApps:YES]; [_searchWindow makeKeyAndOrderFront:nil]; [_searchWindow makeFirstResponder:_searchField];
}
- (void)runSearch {
    [_searchRows removeAllObjects];
    size_t found[200];
    size_t n=catalog_search(&_catalog,_searchField.stringValue.UTF8String,found,200);
    for(size_t k=0;k<n;k++) [_searchRows addObject:@(found[k])];
    [_searchTable reloadData];
}
- (void)controlTextDidChange:(NSNotification *)n {
    if(n.object==_searchField) [self runSearch];
}
- (NSInteger)numberOfRowsInTableView:(NSTableView *)t { (void)t; return (NSInteger)_searchRows.count; }
- (id)tableView:(NSTableView *)t objectValueForTableColumn:(NSTableColumn *)c row:(NSInteger)row {
    (void)t; (void)c;
    if(row<0 || (NSUInteger)row>=_searchRows.count) return @"";
    return @(_catalog.entries[_searchRows[(NSUInteger)row].unsignedLongValue].display);
}
- (void)searchCancel:(id)sender { (void)sender; [_searchWindow close]; }
- (void)searchImport:(id)sender {
    (void)sender;
    NSInteger i=_importSlot, row=_searchTable.selectedRow;
    if(i<0 || i>=PRESET_COUNT || row<0 || (NSUInteger)row>=_searchRows.count) return;
    CatalogEntry *e=&_catalog.entries[_searchRows[(NSUInteger)row].unsignedLongValue];
    if([self importText:@(e->settings) source:[NSString stringWithFormat:@"OPRA: %@",@(e->display)] slot:i useOnSuccess:NO]) [_searchWindow close];
}
- (void)teach:(NSButton *)b {
    NSInteger i=b.tag;
    [self observeRoute];
    if(i<0 || i>=PRESET_COUNT || !_ready[i] || ![self canPlayPreset])return;
    _binding[i]=_stable; _prefs[i][@"mode"]=@(_stable);
    [self save]; [self evaluate];
}
- (void)forget:(NSButton *)b {
    NSInteger i=b.tag; if(i<0 || i>=PRESET_COUNT)return;
    _binding[i]=JACK_UNKNOWN; [_prefs[i] removeObjectForKey:@"mode"]; [self save]; [self evaluate];
}
- (void)removePreset:(NSButton *)b {
    NSInteger i=b.tag;
    if(i<0 || i>=PRESET_COUNT || !_ready[i])return;
    NSAlert *ask=[NSAlert new]; ask.messageText=[NSString stringWithFormat:@"Remove the PEQ file from preset %ld?",(long)i+1];
    ask.informativeText=@"The imported copy and its taught jack mapping will be removed. The original file and slot number will stay unchanged.";
    [ask addButtonWithTitle:@"Remove imported copy"]; [ask addButtonWithTitle:@"Cancel"];
    [ask beginSheetModalForWindow:_window completionHandler:^(NSModalResponse result){
        if(result!=NSAlertFirstButtonReturn)return;
        if(self->_active==i) [self stopAudio];
        if(self->_manual==i) self->_manual=-1;
        self->_ready[i]=NO; self->_binding[i]=JACK_UNKNOWN;
        [self->_prefs[i] removeObjectsForKeys:@[@"settings",@"file",@"mode"]];
        [self save]; [self syncShortcuts]; [self evaluate];
    }];
}
- (BOOL)canPlayPreset {
    return !_sleeping && route_can_play(&_route);
}
- (void)choose:(NSButton *)b { [self selectSlot:b.tag]; }
- (void)chooseMenuItem:(NSMenuItem *)item {
    NSInteger i=item.tag;
    if(i<0 || i>=PRESET_COUNT) return;
    if(_ready[i]) [self observeRoute];
    switch(peq_slot_action(_ready[i],[self canPlayPreset])) {
        case SLOT_IMPORT: [self importSlot:i useOnSuccess:YES]; break;
        case SLOT_SELECT: [self selectSlot:i]; break;
        case SLOT_UNAVAILABLE: [self refresh]; break;
    }
}
- (void)selectSlot:(NSInteger)i {
    if(i<0 || i>=PRESET_COUNT || !_ready[i]) return;
    [self observeRoute];
    if(![self canPlayPreset]) return;
    _fault=nil; _manual=(int)i; _armed=YES; [self evaluate];
}
- (void)toggle:(id)sender {
    (void)sender; _fault=nil; _armed=!_armed;
    if(_armed) [self observeRoute];
    [self evaluate];
}
- (void)stopAudio {
    if(_active>=0) JPDebug("stop profile slot=%d: %s",_active+1,_engine.bufferSummary.UTF8String);
    [_watchdog invalidate]; _watchdog=nil;
    [_engine stop]; _active=-1; _wetStarted=0; _preflightSignal=0; _wetOutputAtStart=0;
}
- (void)willSleep:(NSNotification *)n {
    (void)n; _sleeping=YES; memset(_held,0,sizeof _held); [_settle invalidate]; _settle=nil;
    [self stopAudio]; _manual=-1; _stable=JACK_UNKNOWN; route_invalidate(&_route); [self refresh];
}
- (void)didWake:(NSNotification *)n { (void)n; _sleeping=NO; [self observeRoute]; }
- (void)applicationWillTerminate:(NSNotification *)n {
    (void)n; _terminating=YES;
    if(_catalogLoaded) { catalog_free(&_catalog); _catalogLoaded=NO; } [_fallback invalidate]; [_settle invalidate]; [self stopAudio];
    if(_recordMonitor) { [NSEvent removeMonitor:_recordMonitor]; _recordMonitor=nil; }
    for(unsigned i=0;i<JP_SHORTCUT_ACTIONS;i++) [self dropShortcut:i];
    if(_hotHandler) RemoveEventHandler(_hotHandler);
    [self watchOutput:_observedOutput add:NO]; [self watchSystem:NO];
}
- (void)abandon:(NSString *)reason { JPDebug("fall back: %s",reason.UTF8String); [self stopAudio]; _manual=-1; _armed=NO; _fault=reason; }
- (void)startWatchdog {
    if(!route_watchdog(_engine.active,_sleeping) || _watchdog)return;
    _watchdog=[NSTimer timerWithTimeInterval:.18 target:self selector:@selector(checkAudio:) userInfo:nil repeats:YES];
    _watchdog.tolerance=.035; [NSRunLoop.mainRunLoop addTimer:_watchdog forMode:NSRunLoopCommonModes];
}
- (void)checkAudio:(NSTimer *)timer {
    (void)timer; if(!route_watchdog(_engine.active,_sleeping))return;
    BOOL dirty=NO;
    if(_engine.active) {
        unsigned long callbacks=_engine.callbacks, signal=_engine.signalCallbacks;
        NSTimeInterval now=NSProcessInfo.processInfo.systemUptime;
        if(callbacks!=_priorCallbacks) { _priorCallbacks=callbacks; _lastCallback=now; }
        if(_engine.invalidBuffers || now-_lastCallback>1.2) {
            [self abandon:@"The tap did not return supported stereo buffers. Bypassed."]; dirty=YES;
        } else if(!_engine.wet) {
            if(signal>=3 && signal!=_preflightSignal && now-_started>.25) {
                NSString *error=nil;
                [self observeRoute];  // Fresh route read before muting the native path.
                if(!_engine.active || ![self canPlayPreset])return;
                JPDebug("preflight ready: %s",_engine.bufferSummary.UTF8String);
                if([_engine engage:&error]) { _wetStarted=now; _preflightSignal=_engine.signalCallbacks; _wetOutputAtStart=_engine.outputSignalCallbacks; }
                else [self abandon:error?:@"Could not safely engage EQ. Bypassed."];
                dirty=YES;
            } else if(now-_started>8) {
                [self abandon:@"No signal reached the tap. Play audio, check System Audio Recording, then try again. Bypassed."]; dirty=YES;
            } else _preflightSignal=signal;
        } else if(_wetStarted && now-_wetStarted>.6) {
            if(signal==_preflightSignal || _engine.outputSignalCallbacks==_wetOutputAtStart) [self abandon:@"Signal stopped during EQ cut-over. Bypassed."];
            else JPDebug("cut-over continued: %s",_engine.bufferSummary.UTF8String);
            _wetStarted=0; dirty=YES;
        }
    }
    if(dirty) [self refresh];
}
- (void)updateRoute {
#ifdef JP_SPARKLE
    if(_installingUpdate) { [self stopAudio]; return; }
#endif
    BOOL builtin=route_can_play(&_route);
    AudioDeviceID output=_route.candidate.out;
    double hz=_route.candidate.hz;
    Jack j=builtin?_stable:JACK_UNKNOWN;
    bool ready[PRESET_COUNT]; for(int i=0;i<PRESET_COUNT;i++) ready[i]=_ready[i];
    int pick=peq_choose(j,_binding,ready,_manual,!_armed || _sleeping || !builtin);
    if(pick==_active) return;
    [self stopAudio];
    if(pick>=0) {
        NSString *why=nil;
        JPDebug("starting unmuted preflight for slot %d (output=%u, %.0f Hz)",pick+1,output,hz);
        if([_engine start:output profile:&_profiles[pick] error:&why]) {
            _active=pick; _started=_lastCallback=NSProcessInfo.processInfo.systemUptime; _priorCallbacks=0; [self startWatchdog];
        } else [self abandon:why?:@"Could not enable the tap. Bypassed."];
    }
    [self refresh];
}
- (void)evaluate { [self updateRoute]; [self refresh]; }
- (void)updateStatusIcon {
    NSStatusBarButton *button=_item.button;
    if(!button) return;
    int slot=_active>=0 && _engine.wet ? _active+1 : 0;
    NSAppearanceName style=[button.effectiveAppearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua,NSAppearanceNameDarkAqua]];
    NSString *name=[NSString stringWithFormat:@"Badge-%@-%d",[style isEqualToString:NSAppearanceNameDarkAqua]?@"dark":@"light",slot];
    if(![_badgeName isEqualToString:name]) {
        NSURL *one=[NSBundle.mainBundle URLForResource:name withExtension:@"png"];
        NSURL *two=[NSBundle.mainBundle URLForResource:[name stringByAppendingString:@"@2x"] withExtension:@"png"];
        CGFloat width=slot>=10?25:22;
        NSImage *image=[[NSImage alloc] initWithSize:NSMakeSize(width,22)];
        for(NSURL *url in one && two ? @[one,two] : one ? @[one] : two ? @[two] : @[]) {
            NSImageRep *rep=[NSImageRep imageRepWithContentsOfURL:url];
            if(rep) { rep.size=NSMakeSize(width,22); [image addRepresentation:rep]; }
        }
        if(!image.representations.count) image=[NSImage imageWithSystemSymbolName:@"headphones" accessibilityDescription:@"Headphoner"];
        button.image=image;
        _badgeName=name;
    }
    NSString *label=slot?[NSString stringWithFormat:@"Headphoner: EQ active, preset %d, %@",slot,_prefs[_active][@"name"]]:@"Headphoner: direct playback, EQ off";
    if(![button.toolTip isEqualToString:label]) { button.toolTip=label; [button setAccessibilityLabel:label]; }
}
- (void)refresh {
    BOOL supported=[self canPlayPreset];
    NSString *route=_active>=0 && _engine.wet?[NSString stringWithFormat:@"EQ: %@",_prefs[_active][@"name"]]:_active>=0?@"Checking tap · direct audio":_armed?@"Armed · direct audio":@"Bypassed · direct audio";
    _headline.stringValue=[NSString stringWithFormat:@"%@   ·   %@",LabelFor(_stable),route];
    _start.title=_armed?@"Bypass":@"Enable EQ";
    _note.stringValue=_fault?:(_active>=0 && !_engine.wet?@"Play a song to check the tap before switching to EQ.":_active>=0?@"Processing locally. Bypass returns to the native output route.":
       (supported?@"Use a preset now, or teach this jack reading to a preset you have imported.":@"Plug in directly and select the built-in output in Sound settings."));
    [self updateStatusIcon];
    for(int i=0;i<PRESET_COUNT;i++) {
        NSString *file=_prefs[i][@"file"]?:@"Imported file";
        NSString *line=_ready[i]?[NSString stringWithFormat:@"%@ · %zu bands · %+.1f dB preamp",file,_profiles[i].count,_profiles[i].preamp]:@"No PEQ file";
        if(_binding[i]!=JACK_UNKNOWN) {
            int count=0;for(int k=0;k<PRESET_COUNT;k++) if(_binding[k]==_binding[i]) count++;
            line=[line stringByAppendingFormat:@" · %@%@",LabelFor(_binding[i]),count>1?@" (manual only)":@""];
        }
        _info[i].stringValue=line; _info[i].toolTip=line;
        _choose[i].title=_active==i?(_engine.wet?@"In use":@"Checking…"):@"Use";
        _choose[i].enabled=supported && _ready[i] && _active!=i;
        _teach[i].enabled=supported && _ready[i] && _binding[i]!=_stable;
        _forget[i].enabled=_binding[i]!=JACK_UNKNOWN;
        _remove[i].enabled=_ready[i];
    }
    [_menu removeAllItems];
    NSMenuItem *item=nil;
    // A settled, explicitly unplugged jack cannot use EQ. Keep the armed state.
    BOOL showToggle=_stable!=JACK_EMPTY;
    if(showToggle) {
        item=[_menu addItemWithTitle:_armed?@"Bypass EQ":@"Enable EQ" action:@selector(toggle:) keyEquivalent:@""];
        item.target=self;
    }
    BOOL anyReady=NO; for(int i=0;i<PRESET_COUNT;i++) if(_ready[i]) {anyReady=YES; break;}
    if(showToggle && anyReady) [_menu addItem:NSMenuItem.separatorItem];
    for(int i=0;i<PRESET_COUNT;i++) {
        if(!_ready[i])continue;
        SlotAction action=peq_slot_action(_ready[i],supported);
        NSString *name=[NSString stringWithFormat:@"%d · %@",i+1,_prefs[i][@"name"]];
        item=[_menu addItemWithTitle:name action:@selector(chooseMenuItem:) keyEquivalent:@""];
        item.target=self; item.tag=i; item.enabled=action!=SLOT_UNAVAILABLE;
        if(_active==i) item.state=_engine.wet?NSControlStateValueOn:NSControlStateValueMixed;
    }
    if(_menu.numberOfItems) [_menu addItem:NSMenuItem.separatorItem];
    [_menu addItemWithTitle:@"Manage presets…" action:@selector(showWindow:) keyEquivalent:@""].target=self;
    [_menu addItemWithTitle:@"Quit Headphoner" action:@selector(terminate:) keyEquivalent:@""].target=NSApp;
}
@end

int main(int argc,const char **argv) {
    @autoreleasepool {
        if(argc==2 && !strcmp(argv[1],"--debug")) JPSetDebug(true);
        if(argc==2 && !strcmp(argv[1],"--jack")) {
            NSString *s=JPJackMode();
            printf("Jack: %s\nDefault output: %s\n",s?s.UTF8String:"Unavailable",JPBuiltinOutput(JPDefaultOutput())?"Built-in":"Other or unavailable");
            return s?0:1;
        }
        NSApplication *a=NSApplication.sharedApplication; JackApp *delegate=[JackApp new];
        a.delegate=delegate; [a setActivationPolicy:NSApplicationActivationPolicyAccessory]; [a run];
    }
    return 0;
}
