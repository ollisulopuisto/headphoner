#import <AppKit/AppKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "engine.h"
#import "catalog.h"
#include "route.h"
#include "shortcut.h"
#include "selkea.h"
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
@interface JPListDocument : NSView
@end
@implementation JPListDocument
- (BOOL)isFlipped { return YES; }
@end
@interface JPWindow : NSWindow
@end
@implementation JPWindow
- (void)cancelOperation:(id)sender { (void)sender; [self performClose:nil]; }
@end
static NSStackView *Stack(NSUserInterfaceLayoutOrientation axis, CGFloat spacing, NSArray<NSView *> *views) {
    NSStackView *x=[NSStackView stackViewWithViews:views]; x.orientation=axis; x.spacing=spacing;
    x.alignment=axis==NSUserInterfaceLayoutOrientationVertical ? NSLayoutAttributeLeading : NSLayoutAttributeCenterY;
    return x;
}
static NSButton *JPButton(NSString *s,id target,SEL a) {
    NSButton *b=[NSButton buttonWithTitle:s target:target action:a]; b.bezelStyle=NSBezelStyleRounded; return b;
}

@interface JackApp : NSObject <NSApplicationDelegate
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
    NSMutableSet<NSWindow *> *_openUserWindows;
    NSMenu *_menu;
    NSTextField *_headline,*_note;
    NSTextField *_name[PRESET_COUNT],*_info[PRESET_COUNT];
    NSButton *_start,*_choose[PRESET_COUNT],*_actions[PRESET_COUNT],*_assign;
    NSBox *_presetRows[PRESET_COUNT];
    NSTextField *_modeSummary[2];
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
    NSInteger _importSlot;
    BOOL _pasteRequiresEmptySlot;
    NSWindow *_pasteWindow;
    NSTextView *_pasteView;
    NSWindow *_onboardWindow;
    JPCatalogPicker *_catalogPicker;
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
- (void)showUserWindow:(NSWindow *)window {
    if(!window) return;
    // Remain a menu-bar app at idle, but join the app switcher while a window is open.
    [_openUserWindows addObject:window];
    if(NSApp.activationPolicy!=NSApplicationActivationPolicyRegular &&
       ![NSApp setActivationPolicy:NSApplicationActivationPolicyRegular]) JPDebug("could not join the app switcher");
    [NSApp activateIgnoringOtherApps:YES]; [window makeKeyAndOrderFront:nil];
}
- (void)userWindowWillClose:(NSNotification *)note {
    NSWindow *window=note.object;
    if(![_openUserWindows containsObject:window]) return;
    [_openUserWindows removeObject:window];
    // Welcome can close and immediately open Manage Presets; don't cycle through accessory then.
    dispatch_async(dispatch_get_main_queue(), ^{
        if(!self->_openUserWindows.count && NSApp.activationPolicy==NSApplicationActivationPolicyRegular &&
           ![NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory]) JPDebug("could not return to menu-bar-only mode");
    });
}
- (void)showWindow:(id)sender { (void)sender; [self showUserWindow:_window]; }
- (void)applicationDidFinishLaunching:(NSNotification *)n {
    (void)n;
    _openUserWindows=[NSMutableSet set];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(userWindowWillClose:)
        name:NSWindowWillCloseNotification object:nil];
    _engine=[JPEngine new]; _manual=_active=-1;
    [self loadPrefs]; [self buildMainMenu]; [self buildWindow]; [self initializeShortcuts];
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
    [self watchSystem:YES]; [self observeRoute];
    BOOL anyReady=NO;
    for(int i=0;i<PRESET_COUNT;i++) if(_ready[i]) { anyReady=YES; break; }
    if(!anyReady && ![NSUserDefaults.standardUserDefaults boolForKey:@"OnboardingDoneV1"]) [self showOnboarding:nil];
    else [self showWindow:nil];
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
- (void)buildMainMenu {
    NSMenu *bar=[NSMenu new],*app=[NSMenu new],*edit=[[NSMenu alloc] initWithTitle:@"Edit"],*win=[[NSMenu alloc] initWithTitle:@"Window"];
    [app addItemWithTitle:@"About Headphoner" action:@selector(orderFrontStandardAboutPanel:) keyEquivalent:@""];
    [app addItem:NSMenuItem.separatorItem];
    [app addItemWithTitle:@"Settings…" action:@selector(showWindow:) keyEquivalent:@","].target=self;
    [app addItem:NSMenuItem.separatorItem];
    [app addItemWithTitle:@"Hide Headphoner" action:@selector(hide:) keyEquivalent:@"h"];
    [app addItemWithTitle:@"Hide Others" action:@selector(hideOtherApplications:) keyEquivalent:@"h"].keyEquivalentModifierMask=NSEventModifierFlagOption|NSEventModifierFlagCommand;
    [app addItem:NSMenuItem.separatorItem];
    [app addItemWithTitle:@"Quit Headphoner" action:@selector(terminate:) keyEquivalent:@"q"];
    [edit addItemWithTitle:@"Undo" action:@selector(undo:) keyEquivalent:@"z"];
    [edit addItemWithTitle:@"Redo" action:@selector(redo:) keyEquivalent:@"Z"];
    [edit addItem:NSMenuItem.separatorItem];
    [edit addItemWithTitle:@"Cut" action:@selector(cut:) keyEquivalent:@"x"];
    [edit addItemWithTitle:@"Copy" action:@selector(copy:) keyEquivalent:@"c"];
    [edit addItemWithTitle:@"Paste" action:@selector(paste:) keyEquivalent:@"v"];
    [edit addItemWithTitle:@"Select All" action:@selector(selectAll:) keyEquivalent:@"a"];
    [win addItemWithTitle:@"Close" action:@selector(performClose:) keyEquivalent:@"w"];
    [win addItemWithTitle:@"Minimize" action:@selector(performMiniaturize:) keyEquivalent:@"m"];
    for(NSMenu *m in @[app,edit,win]) [bar addItemWithTitle:m.title action:NULL keyEquivalent:@""].submenu=m;
    NSApp.mainMenu=bar; NSApp.windowsMenu=win;
}
- (NSStackView *)presetColumns:(NSArray<NSView *> *)views {
    const CGFloat widths[]={48,22,218,152,88};
    for(NSUInteger i=0;i<views.count;i++) [views[i].widthAnchor constraintEqualToConstant:widths[i]].active=YES;
    return Stack(NSUserInterfaceLayoutOrientationHorizontal,SelkeaSpace4,views);
}
- (void)buildPresetPane:(NSView *)pane {
    NSStackView *header=[self presetColumns:@[Label(@"Active",SelkeaTextXs,NSFontWeightSemibold),[NSView new],
       Label(@"Preset",SelkeaTextXs,NSFontWeightSemibold),Label(@"Auto-switch",SelkeaTextXs,NSFontWeightSemibold),[NSView new]]];
    NSScrollView *scroll=[NSScrollView new]; scroll.hasVerticalScroller=YES; scroll.autohidesScrollers=YES;
    scroll.borderType=NSBezelBorder;
    const CGFloat rowHeight=36;
    NSView *doc=[[JPListDocument alloc] initWithFrame:NSMakeRect(0,0,660,PRESET_COUNT*rowHeight)];
    doc.autoresizingMask=NSViewWidthSizable; scroll.documentView=doc;
    for(int i=0;i<PRESET_COUNT;i++) {
        NSTextField *num=Label([NSString stringWithFormat:@"%d",i+1],SelkeaTextXs,NSFontWeightMedium);
        num.textColor=NSColor.secondaryLabelColor;
        _name[i]=Label(@"",SelkeaTextMd,NSFontWeightSemibold); _name[i].lineBreakMode=NSLineBreakByTruncatingTail;
        _info[i]=Label(@"",SelkeaTextSm,NSFontWeightRegular); _info[i].textColor=NSColor.secondaryLabelColor;
        _info[i].lineBreakMode=NSLineBreakByTruncatingTail;
        // Independent native radio cells: playback owns selection, not the button action.
        _choose[i]=[NSButton radioButtonWithTitle:@"" target:self action:@selector(choose:)]; _choose[i].tag=i;
        NSView *radioCell=[NSView new]; [radioCell addSubview:_choose[i]]; _choose[i].translatesAutoresizingMaskIntoConstraints=NO;
        [NSLayoutConstraint activateConstraints:@[[_choose[i].centerXAnchor constraintEqualToAnchor:radioCell.centerXAnchor],
           [_choose[i].centerYAnchor constraintEqualToAnchor:radioCell.centerYAnchor],[radioCell.heightAnchor constraintEqualToConstant:26]]];
        _actions[i]=JPButton(@"Import…",self,@selector(presetActionMenu:)); _actions[i].tag=i;
        NSBox *row=[[NSBox alloc] initWithFrame:NSMakeRect(0,i*rowHeight,doc.bounds.size.width,rowHeight)];
        row.boxType=NSBoxCustom; row.borderWidth=0; row.contentViewMargins=NSZeroSize;
        row.autoresizingMask=NSViewWidthSizable; [doc addSubview:row]; _presetRows[i]=row;
        NSStackView *cols=[self presetColumns:@[radioCell,num,_name[i],_info[i],_actions[i]]];
        cols.translatesAutoresizingMaskIntoConstraints=NO; [row.contentView addSubview:cols];
        [NSLayoutConstraint activateConstraints:@[[cols.leadingAnchor constraintEqualToAnchor:row.contentView.leadingAnchor constant:13],
           [cols.centerYAnchor constraintEqualToAnchor:row.contentView.centerYAnchor]]];
    }
    NSTextField *assignHeader=Label(@"Auto-switch by jack mode",SelkeaTextMd,NSFontWeightSemibold);
    _assign=JPButton(@"Assign…",self,@selector(assignCurrentMode:));
    _modeSummary[0]=Label(@"",SelkeaTextSm,NSFontWeightRegular);
    _modeSummary[1]=Label(@"",SelkeaTextSm,NSFontWeightRegular);
    for(NSTextField *label in @[_modeSummary[0],_modeSummary[1]]) {
        label.lineBreakMode=NSLineBreakByTruncatingTail;
        [label.widthAnchor constraintEqualToConstant:300].active=YES;
    }
    NSStackView *modes=Stack(NSUserInterfaceLayoutOrientationHorizontal,SelkeaSpace5,@[_modeSummary[0],_modeSummary[1]]);
    NSTextField *hint=Label(@"Headphoner reads the jack mode, not the headphone model.",SelkeaTextXs,NSFontWeightRegular);
    hint.textColor=NSColor.secondaryLabelColor;
    for(NSView *v in @[header,scroll,assignHeader,_assign,modes,hint]) {
        v.translatesAutoresizingMaskIntoConstraints=NO; [pane addSubview:v];
    }
    [NSLayoutConstraint activateConstraints:@[
      [header.topAnchor constraintEqualToAnchor:pane.topAnchor constant:12],[header.leadingAnchor constraintEqualToAnchor:pane.leadingAnchor constant:25],
      [scroll.topAnchor constraintEqualToAnchor:header.bottomAnchor constant:6],[scroll.leadingAnchor constraintEqualToAnchor:pane.leadingAnchor constant:12],
      [scroll.trailingAnchor constraintEqualToAnchor:pane.trailingAnchor constant:-12],
      [assignHeader.topAnchor constraintEqualToAnchor:scroll.bottomAnchor constant:14],[assignHeader.leadingAnchor constraintEqualToAnchor:scroll.leadingAnchor],
      [_assign.centerYAnchor constraintEqualToAnchor:assignHeader.centerYAnchor],[_assign.trailingAnchor constraintEqualToAnchor:scroll.trailingAnchor],
      [modes.topAnchor constraintEqualToAnchor:assignHeader.bottomAnchor constant:8],[modes.leadingAnchor constraintEqualToAnchor:assignHeader.leadingAnchor],
      [hint.topAnchor constraintEqualToAnchor:modes.bottomAnchor constant:6],[hint.leadingAnchor constraintEqualToAnchor:assignHeader.leadingAnchor],
      [hint.bottomAnchor constraintEqualToAnchor:pane.bottomAnchor constant:-12]]];
}
- (void)buildWindow {
    _window=[[JPWindow alloc] initWithContentRect:NSMakeRect(0,0,720,510)
       styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskMiniaturizable backing:NSBackingStoreBuffered defer:NO];
    _window.title=@"Headphoner"; _window.releasedWhenClosed=NO; [_window center];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(windowResigned:) name:NSWindowDidResignKeyNotification object:_window];
    NSView *root=_window.contentView;
    _headline=Label(@"EQ bypassed",SelkeaTextLg,NSFontWeightSemibold);
    _headline.lineBreakMode=NSLineBreakByTruncatingTail;
    _note=Label(@"",SelkeaTextXs,NSFontWeightRegular); _note.textColor=NSColor.secondaryLabelColor;
    _note.lineBreakMode=NSLineBreakByTruncatingTail;
    _start=JPButton(@"Enable EQ",self,@selector(toggle:));
    NSMutableArray<NSView *> *controls=[NSMutableArray arrayWithObject:_start];
#ifdef JP_SPARKLE
    NSButton *check=JPButton(@"Check for Updates…",self,@selector(checkForUpdates:));
    check.controlSize=NSControlSizeSmall; [controls addObject:check];
#endif
    NSStackView *actions=Stack(NSUserInterfaceLayoutOrientationHorizontal,SelkeaSpace4,controls);
    for(NSView *v in @[_headline,_note,actions]) { v.translatesAutoresizingMaskIntoConstraints=NO; [root addSubview:v]; }
    NSTabView *tabs=[NSTabView new]; tabs.translatesAutoresizingMaskIntoConstraints=NO; [root addSubview:tabs];
    [NSLayoutConstraint activateConstraints:@[[_headline.topAnchor constraintEqualToAnchor:root.topAnchor constant:SelkeaSpace5],
      [_headline.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:SelkeaSpace6],
      [actions.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-SelkeaSpace6],[actions.centerYAnchor constraintEqualToAnchor:_headline.centerYAnchor],
      [_headline.trailingAnchor constraintLessThanOrEqualToAnchor:actions.leadingAnchor constant:-SelkeaSpace4],
      [_note.topAnchor constraintEqualToAnchor:_headline.bottomAnchor constant:SelkeaSpace2],[_note.leadingAnchor constraintEqualToAnchor:_headline.leadingAnchor],
      [_note.trailingAnchor constraintLessThanOrEqualToAnchor:actions.trailingAnchor],
      [tabs.topAnchor constraintEqualToAnchor:_note.bottomAnchor constant:SelkeaSpace4],[tabs.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:SelkeaSpace5],
      [tabs.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-SelkeaSpace5],[tabs.bottomAnchor constraintEqualToAnchor:root.bottomAnchor constant:-SelkeaSpace5]]];
    NSView *presets=[NSView new],*keys=[NSView new];
    NSTabViewItem *pi=[[NSTabViewItem alloc] initWithIdentifier:@"presets"]; pi.label=@"Presets"; pi.view=presets; [tabs addTabViewItem:pi];
    NSTabViewItem *ki=[[NSTabViewItem alloc] initWithIdentifier:@"shortcuts"]; ki.label=@"Shortcuts"; ki.view=keys; [tabs addTabViewItem:ki];
    [self buildPresetPane:presets];
    NSMutableArray *bindings=[NSMutableArray array];
    _shortcutNote=Label(@"Choose Edit or Clear to change a binding.",SelkeaTextXs,NSFontWeightRegular);
    _shortcutNote.textColor=NSColor.secondaryLabelColor; [bindings addObject:_shortcutNote];
    for(unsigned i=0;i<JP_SHORTCUT_ACTIONS;i++) {
        NSTextField *label=Label(i?[NSString stringWithFormat:@"Preset %u",i]:@"Toggle EQ",SelkeaTextSm,NSFontWeightMedium);
        [label.widthAnchor constraintEqualToConstant:96].active=YES;
        _keyView[i]=Label(@"",SelkeaTextSm,NSFontWeightRegular); _keyView[i].font=[NSFont monospacedDigitSystemFontOfSize:SelkeaTextSm weight:NSFontWeightRegular]; [_keyView[i].widthAnchor constraintEqualToConstant:180].active=YES;
        _keyEdit[i]=JPButton(@"Edit",self,@selector(editShortcut:)); _keyEdit[i].tag=i;
        [_keyEdit[i].widthAnchor constraintEqualToConstant:72].active=YES;
        _keyClear[i]=JPButton(@"Clear",self,@selector(clearShortcut:)); _keyClear[i].tag=i;
        [bindings addObject:Stack(NSUserInterfaceLayoutOrientationHorizontal,SelkeaSpace4,@[label,_keyView[i],_keyEdit[i],_keyClear[i]])];
    }
    NSStackView *ks=Stack(NSUserInterfaceLayoutOrientationVertical,SelkeaSpace3,bindings);
    ks.translatesAutoresizingMaskIntoConstraints=NO; [keys addSubview:ks];
    [NSLayoutConstraint activateConstraints:@[[ks.topAnchor constraintEqualToAnchor:keys.topAnchor constant:SelkeaSpace5],
      [ks.leadingAnchor constraintEqualToAnchor:keys.leadingAnchor constant:SelkeaSpace5]]];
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
    [self refreshShortcuts];    // Menu keys and tooltips name the bound shortcuts.
    if(_menu) [self refresh];
}
- (void)hotAction:(unsigned)i pressed:(BOOL)pressed {
    if(i>=JP_SHORTCUT_ACTIONS || _terminating || _sleeping)return;
    if(!pressed) { _held[i]=NO; return; }
    if(_held[i] || _recording>=0)return;
    _held[i]=YES;
    if(i==0) [self toggle:nil]; else [self selectSlot:i-1];
}
// The key a global shortcut is bound to, in the form a menu item shows, or nil.
- (NSString *)menuKey:(unsigned)i {
    if(i>=JP_SHORTCUT_ACTIONS || !_hot[i])return nil;
    NSString *label=[self shortcutLabel:i];
    NSString *key=[label stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"⌃⌥⇧⌘"]];
    return key.length==1?key.lowercaseString:nil;
}
- (void)showKey:(unsigned)i on:(NSMenuItem *)item {
    NSString *key=[self menuKey:i]; if(!key)return;
    uint32_t m=_shortcuts[i].modifiers;
    item.keyEquivalent=key;
    item.keyEquivalentModifierMask=(m&JP_CONTROL?NSEventModifierFlagControl:0)|(m&JP_OPTION?NSEventModifierFlagOption:0)|
       (m&JP_SHIFT?NSEventModifierFlagShift:0)|(m&JP_COMMAND?NSEventModifierFlagCommand:0);
}
// Tooltip format: "Enable EQ (⌃⌥E)", the key only while it is bound.
- (NSString *)tip:(NSString *)name action:(unsigned)i {
    return i<JP_SHORTCUT_ACTIONS && _hot[i]?[NSString stringWithFormat:@"%@ (%@)",name,[self shortcutLabel:i]]:name;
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
- (void)renamePreset:(NSMenuItem *)item {
    NSInteger i=item.tag; if(i<0 || i>=PRESET_COUNT) return;
    NSAlert *ask=[NSAlert new]; ask.messageText=@"Rename preset";
    [ask addButtonWithTitle:@"Rename"]; [ask addButtonWithTitle:@"Cancel"];
    NSTextField *field=[NSTextField textFieldWithString:_prefs[i][@"name"]];
    field.frame=NSMakeRect(0,0,270,24); ask.accessoryView=field;
    [field setAccessibilityLabel:@"Preset name"]; [ask.window setInitialFirstResponder:field];
    [ask beginSheetModalForWindow:_window completionHandler:^(NSModalResponse r){
        if(r!=NSAlertFirstButtonReturn) return;
        NSString *name=[field.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if(!name.length) name=[NSString stringWithFormat:@"Headphone %ld",(long)i+1];
        if(name.length>28) name=[name substringToIndex:NSMaxRange([name rangeOfComposedCharacterSequenceAtIndex:27])];
        self->_prefs[i][@"name"]=name; [self save]; [self refresh];
    }];
}
- (void)addPresetAction:(NSMenu *)menu title:(NSString *)title action:(SEL)action slot:(NSInteger)i {
    NSMenuItem *item=[menu addItemWithTitle:title action:action keyEquivalent:@""]; item.target=self; item.tag=i;
}
- (void)presetActionMenu:(NSButton *)sender {
    NSInteger i=sender.tag;
    if(i<0 || i>=PRESET_COUNT) return;
    NSMenu *m=[NSMenu new]; BOOL ready=_ready[i];
    if(ready) [self addPresetAction:m title:@"Rename…" action:@selector(renamePreset:) slot:i];
    if(!ready) [self addPresetAction:m title:@"Choose by Model…" action:@selector(presetImportCatalog:) slot:i];
    [self addPresetAction:m title:ready?@"Replace from File…":@"Import File…" action:@selector(presetImportFile:) slot:i];
    [self addPresetAction:m title:ready?@"Paste Replacement…":@"Paste Text…" action:@selector(presetImportPaste:) slot:i];
    if(!ready) [self addPresetAction:m title:@"Rename…" action:@selector(renamePreset:) slot:i];
    if(ready) {
        if([_prefs[i][@"catalog_source"] isKindOfClass:NSString.class])
            [self addPresetAction:m title:@"Preset Source…" action:@selector(showPresetSource:) slot:i];
        if(_binding[i]!=JACK_UNKNOWN) [self addPresetAction:m title:@"Remove assignment" action:@selector(removeAssignment:) slot:i];
        [m addItem:NSMenuItem.separatorItem];
        [self addPresetAction:m title:@"Remove Imported Copy…" action:@selector(removePreset:) slot:i];
    }
    [m popUpMenuPositioningItem:nil atLocation:NSMakePoint(0,sender.bounds.size.height+4) inView:sender];
}
- (void)presetImportFile:(NSMenuItem *)item {
    [self importSlot:item.tag useOnSuccess:NO requiresEmptySlot:NO];
}
- (void)presetImportPaste:(NSMenuItem *)item {
    [self showPaste:item.tag requiresEmptySlot:NO];
}
- (BOOL)importText:(NSString *)text source:(NSString *)source slot:(NSInteger)i useOnSuccess:(BOOL)useOnSuccess inWindow:(NSWindow *)window {
    if(i<0 || i>=PRESET_COUNT) return NO;
    Profile q;
    char why[250]="Choose UTF-8 parametric EQ text up to 128 KB without embedded NUL bytes.";
    NSUInteger length=[text lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
    const char *bytes=length>0 && length<=131072?text.UTF8String:NULL;
    if(!bytes || memchr(bytes,0,length) || !peq_parse(bytes,&q,why,sizeof why)) {
        NSAlert *a=[NSAlert new]; a.messageText=@"Could not import that PEQ text"; a.informativeText=@(why);
        [a beginSheetModalForWindow:window completionHandler:nil]; return NO;
    }
    BOOL wasReady=_ready[i];
    _profiles[i]=q; _ready[i]=YES; _prefs[i][@"settings"]=text; _prefs[i][@"file"]=source;
    [_prefs[i] removeObjectsForKeys:@[@"catalog_id",@"catalog_source"]];
    if(wasReady) { _binding[i]=JACK_UNKNOWN; [_prefs[i] removeObjectForKey:@"mode"]; }
    if(_active==i) { [self stopAudio]; _manual=-1; }
    [self save]; [self syncShortcuts];
    if(useOnSuccess && [self canPlayPreset]) [self selectSlot:i];
    else [self evaluate];
    return YES;
}
- (BOOL)requireEmptyImportSlot:(NSInteger)i inWindow:(NSWindow *)window {
    if(!_ready[i]) return YES;
    NSAlert *a=[NSAlert new]; a.messageText=@"That preset slot is no longer empty";
    a.informativeText=@"Choose an empty slot from Manage Presets to import your correction.";
    [a beginSheetModalForWindow:window completionHandler:nil];
    return NO;
}
- (void)importSlot:(NSInteger)i useOnSuccess:(BOOL)useOnSuccess requiresEmptySlot:(BOOL)requiresEmptySlot {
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
       if(requiresEmptySlot && ![self requireEmptyImportSlot:i inWindow:self->_window]) return;
       [self importText:text source:url.lastPathComponent?:@"PEQ" slot:i useOnSuccess:useOnSuccess inWindow:self->_window];
    }];
}
- (void)showPaste:(NSInteger)i requiresEmptySlot:(BOOL)requiresEmptySlot {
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
    if(!_pasteWindow.attachedSheet && (!_pasteWindow.visible || _importSlot!=i || _pasteRequiresEmptySlot!=requiresEmptySlot)) {
        _pasteView.string=@"";
        _importSlot=i;
        _pasteRequiresEmptySlot=requiresEmptySlot;
        _pasteWindow.title=[NSString stringWithFormat:@"Paste PEQ text into preset %ld",(long)i+1];
    }
    [self showUserWindow:_pasteWindow]; [_pasteWindow makeFirstResponder:_pasteView];
}
- (NSInteger)firstEmptySlot {
    for(int i=0;i<PRESET_COUNT;i++) if(!_ready[i]) return i;
    return -1;
}
- (void)showPresetSource:(NSMenuItem *)item {
    NSInteger i=item.tag;
    if(i<0 || i>=PRESET_COUNT || !_ready[i] || ![_prefs[i][@"catalog_source"] isKindOfClass:NSString.class]) return;
    NSURLComponents *source=[NSURLComponents componentsWithString:_prefs[i][@"catalog_source"]];
    NSURL *url=([source.scheme isEqualToString:@"https"] && [source.host isEqualToString:@"www.dropbox.com"] &&
        !source.user && !source.password && !source.port && !source.fragment &&
        [source.path.pathExtension.lowercaseString isEqualToString:@"pdf"])?source.URL:nil;
    NSAlert *alert=[NSAlert new]; alert.messageText=@"Preset by oratory1990";
    alert.informativeText=@"From OPRA's direct oratory1990 collection, shared under CC BY-SA 4.0. Headphoner converted the filter settings to its local format.";
    [alert addButtonWithTitle:@"Done"];
    if(url) [alert addButtonWithTitle:@"Open Original PDF in Browser"];
    [alert beginSheetModalForWindow:_window completionHandler:^(NSModalResponse response){
        if(url && response==NSAlertSecondButtonReturn) [NSWorkspace.sharedWorkspace openURL:url];
    }];
}
- (void)addCatalogPreset:(NSDictionary *)row slot:(NSInteger)i {
    if(i<0 || i>=PRESET_COUNT || !row || ![self requireEmptyImportSlot:i inWindow:_window]) return;
    NSString *text=row[@"peq"], *title=row[@"title"];
    const char *bytes=text.UTF8String;
    NSUInteger length=[text lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
    Profile profile;
    if(!bytes || !length || length>131072 || memchr(bytes,0,length) || !peq_parse(bytes,&profile,NULL,0)) {
        NSAlert *a=[NSAlert new]; a.messageText=@"Could not add this preset";
        a.informativeText=@"This correction uses settings Headphoner cannot read. No preset or audio changed.";
        [a beginSheetModalForWindow:_window completionHandler:nil]; return;
    }
    NSMutableDictionary *saved=_prefs[i];
    NSString *defaultName=[NSString stringWithFormat:@"Headphone %ld",(long)i+1];
    if([saved[@"name"] isEqual:defaultName]) saved[@"name"]=title;
    saved[@"settings"]=text; saved[@"file"]=@"oratory1990 via OPRA";
    saved[@"catalog_id"]=row[@"id"]; saved[@"catalog_source"]=row[@"source"];
    _profiles[i]=profile; _ready[i]=YES;
    _binding[i]=JACK_UNKNOWN; [saved removeObjectForKey:@"mode"];
    // Adding stores settings only. Never select, re-evaluate the audio route, or arm EQ here.
    [self save]; [self syncShortcuts]; [self refresh];
}
- (void)openCatalogForSlot:(NSInteger)i {
    if(i<0 || i>=PRESET_COUNT || _catalogPicker || _window.attachedSheet || ![self requireEmptyImportSlot:i inWindow:_window]) return;
    _catalogPicker=[[JPCatalogPicker alloc] initWithSlot:i];
    __weak JackApp *weakSelf=self;
    [_catalogPicker beginForWindow:_window completion:^(JPCatalogAction action,NSDictionary *row){
        dispatch_async(dispatch_get_main_queue(), ^{
            JackApp *owner=weakSelf; if(!owner) return; owner->_catalogPicker=nil;
            if(action==JPCatalogAdd) [owner addCatalogPreset:row slot:i];
            else if((action==JPCatalogPaste || action==JPCatalogFile) && [owner requireEmptyImportSlot:i inWindow:owner->_window]) {
                if(action==JPCatalogPaste) [owner showPaste:i requiresEmptySlot:YES];
                else [owner importSlot:i useOnSuccess:NO requiresEmptySlot:YES];
            }
        });
    }];
}
- (void)presetImportCatalog:(NSMenuItem *)item { [self openCatalogForSlot:item.tag]; }
- (void)onboardCatalog:(id)sender {
    (void)sender; NSInteger i=[self firstEmptySlot];
    [_onboardWindow close]; [self showWindow:nil];
    if(i>=0) [self openCatalogForSlot:i];
}
- (void)showOnboarding:(id)sender {
    (void)sender;
    if(!_onboardWindow) {
        _onboardWindow=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,470,186)
           styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:NO];
        _onboardWindow.title=@"Welcome to Headphoner"; _onboardWindow.releasedWhenClosed=NO; [_onboardWindow center];
        NSTextField *head=Label(@"Add a headphone preset",17,NSFontWeightSemibold);
        NSTextField *note=Label(@"Choose an offline preset, or bring your own parametric EQ. EQ stays off until you apply a preset.",12,NSFontWeightRegular);
        note.textColor=NSColor.secondaryLabelColor; note.lineBreakMode=NSLineBreakByWordWrapping;
        [note.widthAnchor constraintEqualToConstant:408].active=YES;
        NSButton *paste=JPButton(@"Paste Text…",self,@selector(onboardPaste:));
        NSButton *file=JPButton(@"Import File…",self,@selector(onboardFile:));
        NSButton *skip=JPButton(@"Skip",self,@selector(onboardSkip:)); skip.controlSize=NSControlSizeSmall;
        NSButton *catalog=JPButton(@"Choose by Model…",self,@selector(onboardCatalog:));
        catalog.keyEquivalent=@"\r";
        NSStackView *actions=Stack(NSUserInterfaceLayoutOrientationHorizontal,8,@[skip,paste,file,catalog]);
        NSView *root=_onboardWindow.contentView;
        for(NSView *v in @[head,note,actions]) { v.translatesAutoresizingMaskIntoConstraints=NO; [root addSubview:v]; }
        [NSLayoutConstraint activateConstraints:@[
          [head.topAnchor constraintEqualToAnchor:root.topAnchor constant:18],[head.centerXAnchor constraintEqualToAnchor:root.centerXAnchor],
          [note.topAnchor constraintEqualToAnchor:head.bottomAnchor constant:8],[note.centerXAnchor constraintEqualToAnchor:root.centerXAnchor],
          [actions.topAnchor constraintEqualToAnchor:note.bottomAnchor constant:18],[actions.centerXAnchor constraintEqualToAnchor:root.centerXAnchor]]];
    }
    [self showUserWindow:_onboardWindow];
}
- (void)onboardPaste:(id)sender {
    (void)sender;
    NSInteger i=[self firstEmptySlot];
    [_onboardWindow close]; [self showWindow:nil];
    if(i>=0) [self showPaste:i requiresEmptySlot:YES];
}
- (void)onboardFile:(id)sender {
    (void)sender;
    NSInteger i=[self firstEmptySlot];
    [_onboardWindow close]; [self showWindow:nil];
    if(i>=0) [self importSlot:i useOnSuccess:NO requiresEmptySlot:YES];
}
- (void)onboardSkip:(id)sender {
    (void)sender;
    [NSUserDefaults.standardUserDefaults setBool:YES forKey:@"OnboardingDoneV1"];
    [_onboardWindow close]; [self showWindow:nil];
}
- (void)pasteCancel:(id)sender { (void)sender; _pasteView.string=@""; [_pasteWindow close]; }
- (void)pasteImport:(id)sender {
    (void)sender;
    NSInteger i=_importSlot;
    if(i<0 || i>=PRESET_COUNT) return;
    if(_pasteRequiresEmptySlot && ![self requireEmptyImportSlot:i inWindow:_pasteWindow]) return;
    if([self importText:_pasteView.string source:@"Pasted PEQ text" slot:i useOnSuccess:NO inWindow:_pasteWindow]) {
        _pasteView.string=@"";
        [_pasteWindow close];
    }
}
- (NSArray<NSString *> *)assignmentNames:(unsigned)mask {
    NSMutableArray<NSString *> *names=[NSMutableArray array];
    for(int i=0;i<PRESET_COUNT;i++) if(mask&(1u<<i))
        [names addObject:[NSString stringWithFormat:@"%d · %@",i+1,_prefs[i][@"name"]]];
    return names;
}
- (void)commitAssignment:(NSInteger)i mode:(Jack)mode settings:(NSString *)settings expected:(unsigned)expected previous:(Jack)previous {
    [self observeRoute];
    if(![self canPlayPreset] || _stable!=mode || ![settings isEqual:_prefs[i][@"settings"]] ||
       !peq_move_assignment(mode,_binding,_ready,(int)i,expected,previous)) {
        NSAlert *alert=[NSAlert new]; alert.messageText=@"Assignment wasn't changed";
        alert.informativeText=@"The jack mode or presets changed. Check the current mode and try again.";
        [alert beginSheetModalForWindow:_window completionHandler:nil]; return;
    }
    for(int k=0;k<PRESET_COUNT;k++) {
        if(_binding[k]!=JACK_UNKNOWN) _prefs[k][@"mode"]=@(_binding[k]);
        else [_prefs[k] removeObjectForKey:@"mode"];
    }
    [self save]; [self evaluate];
}
- (void)confirmAssignment:(NSInteger)i mode:(Jack)mode settings:(NSString *)settings {
    if(i<0 || i>=PRESET_COUNT || !_ready[i] || ![settings isEqual:_prefs[i][@"settings"]]) return;
    unsigned expected=peq_assignment_slots(mode,_binding), others=expected&~(1u<<i);
    Jack previous=_binding[i];
    if(!others && previous==mode) return;
    if(!others && previous==JACK_UNKNOWN) {
        [self commitAssignment:i mode:mode settings:settings expected:expected previous:previous]; return;
    }
    NSAlert *ask=[NSAlert new]; ask.messageText=@"Move the auto-switch assignment?";
    NSMutableArray<NSString *> *lines=[NSMutableArray array];
    if(others) [lines addObject:[NSString stringWithFormat:@"%@ is currently assigned to %@.",LabelFor(mode),
        [[self assignmentNames:others] componentsJoinedByString:@", "]]];
    if(previous!=JACK_UNKNOWN && previous!=mode) [lines addObject:[NSString stringWithFormat:@"This also clears %@ from the selected preset.",LabelFor(previous)]];
    [lines addObject:[NSString stringWithFormat:@"Assign %@ to %ld · %@ instead?",LabelFor(mode),(long)i+1,_prefs[i][@"name"]]];
    ask.informativeText=[lines componentsJoinedByString:@"\n\n"];
    [ask addButtonWithTitle:@"Move assignment"]; [ask addButtonWithTitle:@"Cancel"];
    [ask beginSheetModalForWindow:_window completionHandler:^(NSModalResponse r){
        if(r==NSAlertFirstButtonReturn) [self commitAssignment:i mode:mode settings:settings expected:expected previous:previous];
    }];
}
- (void)assignCurrentMode:(id)sender {
    (void)sender; [self observeRoute]; Jack mode=_stable;
    if(![self canPlayPreset] || (mode!=JACK_LOW && mode!=JACK_HIGH)) return;
    NSPopUpButton *presets=[[NSPopUpButton alloc] initWithFrame:NSMakeRect(0,0,270,28) pullsDown:NO];
    [presets setAccessibilityLabel:@"Preset to assign"];
    NSMutableDictionary<NSNumber *,NSString *> *choices=[NSMutableDictionary dictionary];
    for(int i=0;i<PRESET_COUNT;i++) if(_ready[i]) {
        NSString *title=[NSString stringWithFormat:@"%d · %@",i+1,_prefs[i][@"name"]];
        [presets addItemWithTitle:title]; [presets itemAtIndex:presets.numberOfItems-1].tag=i; choices[@(i)]=_prefs[i][@"settings"];
    }
    if(!presets.numberOfItems) return;
    unsigned assigned=peq_assignment_slots(mode,_binding);
    if(assigned && !(assigned&(assigned-1))) {
        for(NSMenuItem *item in presets.itemArray) if(assigned&(1u<<item.tag)) { [presets selectItem:item]; break; }
    }
    NSAlert *ask=[NSAlert new]; ask.messageText=[NSString stringWithFormat:@"Assign a preset to %@",LabelFor(mode)];
    ask.informativeText=@"This sets the preset for the jack mode shown, not for a particular headphone model.";
    [ask addButtonWithTitle:@"Assign"]; [ask addButtonWithTitle:@"Cancel"]; ask.accessoryView=presets;
    [ask beginSheetModalForWindow:_window completionHandler:^(NSModalResponse r){
        if(r!=NSAlertFirstButtonReturn || !presets.selectedItem) return;
        NSInteger i=presets.selectedItem.tag;
        [self confirmAssignment:i mode:mode settings:choices[@(i)]];
    }];
}
- (void)removeAssignment:(NSMenuItem *)item {
    NSInteger i=item.tag; if(i<0 || i>=PRESET_COUNT || _binding[i]==JACK_UNKNOWN) return;
    _binding[i]=JACK_UNKNOWN; [_prefs[i] removeObjectForKey:@"mode"]; [self save]; [self evaluate];
}
- (void)removePreset:(NSMenuItem *)item {
    NSInteger i=item.tag;
    if(i<0 || i>=PRESET_COUNT || !_ready[i])return;
    NSString *settings=_prefs[i][@"settings"];
    NSAlert *ask=[NSAlert new]; ask.messageText=[NSString stringWithFormat:@"Remove the PEQ file from preset %ld?",(long)i+1];
    ask.informativeText=@"The imported copy and its auto-switch assignment will be removed. The original file and slot number will stay unchanged.";
    [ask addButtonWithTitle:@"Remove Imported Copy"]; [ask addButtonWithTitle:@"Cancel"];
    [ask beginSheetModalForWindow:_window completionHandler:^(NSModalResponse result){
        if(result!=NSAlertFirstButtonReturn || ![settings isEqual:self->_prefs[i][@"settings"]])return;
        if(self->_active==i) [self stopAudio];
        if(self->_manual==i) self->_manual=-1;
        self->_ready[i]=NO; self->_binding[i]=JACK_UNKNOWN;
        [self->_prefs[i] removeObjectsForKeys:@[@"settings",@"file",@"mode",@"catalog_id",@"catalog_source"]];
        [self save]; [self syncShortcuts]; [self evaluate];
    }];
}
- (BOOL)canPlayPreset {
    return !_sleeping && route_can_play(&_route);
}
- (void)choose:(NSButton *)b { [self selectSlot:b.tag]; [self refresh]; }
- (void)chooseMenuItem:(NSMenuItem *)item {
    NSInteger i=item.tag;
    if(i<0 || i>=PRESET_COUNT) return;
    if(_ready[i]) [self observeRoute];
    switch(peq_slot_action(_ready[i],[self canPlayPreset])) {
        case SLOT_IMPORT: [self importSlot:i useOnSuccess:YES requiresEmptySlot:NO]; break;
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
    (void)n; _terminating=YES; [_fallback invalidate]; [_settle invalidate]; [self stopAudio];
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
    BOOL wet=_active>=0 && _engine.wet;
    _headline.stringValue=wet?[NSString stringWithFormat:@"EQ active: %@",_prefs[_active][@"name"]]:
        _active>=0?@"Checking EQ · direct audio":_armed?@"EQ armed · direct audio":@"EQ bypassed · direct audio";
    _start.title=_armed?@"Bypass EQ":@"Enable EQ";
    _start.toolTip=[self tip:_start.title action:0];
    NSString *note=_fault?:(_active>=0 && !wet?@"Play audio to finish checking EQ.":
        !supported?@"Plug in directly and select the built-in output in Sound settings.":nil);
    _note.stringValue=note?[NSString stringWithFormat:@"%@ · %@",LabelFor(_stable),note]:
        [NSString stringWithFormat:@"Built-in headphone jack · %@",LabelFor(_stable)];
    _note.toolTip=_note.stringValue;
    [self updateStatusIcon];
    BOOL anyReady=NO;
    unsigned low=peq_assignment_slots(JACK_LOW,_binding), high=peq_assignment_slots(JACK_HIGH,_binding);
    for(int i=0;i<PRESET_COUNT;i++) {
        BOOL ready=_ready[i], selected=wet && _active==i;
        anyReady|=ready;
        NSString *name=_prefs[i][@"name"];
        NSString *defaultName=[NSString stringWithFormat:@"Headphone %d",i+1];
        _name[i].stringValue=ready?name:[name isEqual:defaultName]?@"Empty slot":name;
        _name[i].textColor=ready?NSColor.labelColor:NSColor.secondaryLabelColor;
        NSString *file=_prefs[i][@"file"]?:@"Imported file";
        _name[i].toolTip=ready?[NSString stringWithFormat:@"%@ · %@ · %zu bands · %+.1f dB preamp",name,file,_profiles[i].count,_profiles[i].preamp]:@"Import a parametric EQ correction into this slot.";
        Jack mode=_binding[i]; unsigned mask=mode==JACK_LOW?low:mode==JACK_HIGH?high:0;
        _info[i].stringValue=!ready?@"":!mask?@"Not assigned":
            [NSString stringWithFormat:@"%@%@",LabelFor(mode),(mask&(mask-1))?@" (manual only)":@""];
        _info[i].toolTip=_info[i].stringValue;
        _choose[i].toolTip=[self tip:[NSString stringWithFormat:@"Apply preset %d: %@",i+1,name] action:(unsigned)i+1];
        [_choose[i] setAccessibilityLabel:ready?[NSString stringWithFormat:@"Apply preset %d, %@",i+1,name]:[NSString stringWithFormat:@"Preset %d is empty",i+1]];
        _choose[i].state=selected?NSControlStateValueOn:NSControlStateValueOff;
        _choose[i].enabled=supported && ready;
        _presetRows[i].fillColor=selected?[NSColor.selectedContentBackgroundColor colorWithAlphaComponent:.10]:NSColor.controlBackgroundColor;
        _actions[i].title=ready?@"⋯":@"Import…";
        _actions[i].toolTip=ready?@"Preset actions":@"Import from a file or paste parametric EQ text";
        [_actions[i] setAccessibilityLabel:[NSString stringWithFormat:ready?@"Actions for preset %d":@"Import into preset %d",i+1]];
    }
    for(int k=0;k<2;k++) {
        unsigned mask=k?high:low;
        NSString *summary=!mask?@"Not assigned":(mask&(mask-1))?@"Multiple presets (manual only)":[self assignmentNames:mask].firstObject;
        _modeSummary[k].stringValue=[NSString stringWithFormat:@"%@: %@",LabelFor(k?JACK_HIGH:JACK_LOW),summary];
        _modeSummary[k].toolTip=_modeSummary[k].stringValue;
    }
    _assign.enabled=anyReady && supported && (_stable==JACK_LOW || _stable==JACK_HIGH);
    _assign.toolTip=_assign.enabled?@"Choose a preset for the current jack mode.":@"Import a preset and connect a supported jack to assign it.";
    [_menu removeAllItems];
    NSMenuItem *item=nil;
    // A settled, explicitly unplugged jack cannot use EQ. Keep the armed state.
    BOOL showToggle=_stable!=JACK_EMPTY;
    if(showToggle) {
        item=[_menu addItemWithTitle:_armed?@"Bypass EQ":@"Enable EQ" action:@selector(toggle:) keyEquivalent:@""];
        item.target=self; [self showKey:0 on:item];
    }
    if(showToggle && anyReady) [_menu addItem:NSMenuItem.separatorItem];
    for(int i=0;i<PRESET_COUNT;i++) {
        if(!_ready[i])continue;
        SlotAction action=peq_slot_action(_ready[i],supported);
        NSString *name=[NSString stringWithFormat:@"%d · %@",i+1,_prefs[i][@"name"]];
        item=[_menu addItemWithTitle:name action:@selector(chooseMenuItem:) keyEquivalent:@""];
        item.target=self; item.tag=i; item.enabled=action!=SLOT_UNAVAILABLE; [self showKey:(unsigned)i+1 on:item];
        if(_active==i) item.state=_engine.wet?NSControlStateValueOn:NSControlStateValueMixed;
    }
    if(_menu.numberOfItems) [_menu addItem:NSMenuItem.separatorItem];
    [_menu addItemWithTitle:@"Manage Presets…" action:@selector(showWindow:) keyEquivalent:@","].target=self;
    [_menu addItemWithTitle:@"Quit Headphoner" action:@selector(terminate:) keyEquivalent:@"q"].target=NSApp;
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
