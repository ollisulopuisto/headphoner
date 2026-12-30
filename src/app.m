#import <AppKit/AppKit.h>
#import <ServiceManagement/ServiceManagement.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "engine.h"
#import "catalog.h"
#include "preflight.h"
#include "route.h"
#include "login_item.h"
#import "preset_prefs.h"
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
- (NSTimeInterval)animationResizeTime:(NSRect)frame { (void)frame; return SelkeaDurBase; }
@end
static NSStackView *Stack(NSUserInterfaceLayoutOrientation axis, CGFloat spacing, NSArray<NSView *> *views) {
    NSStackView *x=[NSStackView stackViewWithViews:views]; x.orientation=axis; x.spacing=spacing;
    x.alignment=axis==NSUserInterfaceLayoutOrientationVertical ? NSLayoutAttributeLeading : NSLayoutAttributeCenterY;
    return x;
}
static NSButton *JPButton(NSString *s,id target,SEL a) {
    NSButton *b=[NSButton buttonWithTitle:s target:target action:a]; b.bezelStyle=NSBezelStyleRounded; return b;
}

// Settings panes, in toolbar order. The identifier is also what is remembered.
enum { PANE_GENERAL, PANE_PRESETS, PANE_SHORTCUTS, PANE_COUNT };
static NSString *const PaneIDs[PANE_COUNT]={@"general",@"presets",@"shortcuts"};
static NSString *const PaneNames[PANE_COUNT]={@"General",@"Presets",@"Shortcuts"};
static NSString *const PaneIcons[PANE_COUNT]={@"gearshape",@"headphones",@"keyboard"};
static NSString *const PaneKey=@"SettingsPane";
static const CGFloat SettingsWidth=680;
#ifdef JP_SPARKLE
static NSString *const TestVersionsKey=@"OfferTestVersions";
#endif

@interface JackApp : NSObject <NSApplicationDelegate, NSToolbarDelegate
#ifdef JP_SPARKLE
, SPUUpdaterDelegate, SPUStandardUserDriverDelegate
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
    NSMutableDictionary<NSNumber *,NSTextField *> *_name,*_info;
    NSMutableDictionary<NSNumber *,NSButton *> *_choose,*_actions;
    NSMutableDictionary<NSNumber *,NSBox *> *_presetRows;
    NSButton *_start,*_assign,*_openAtLogin;
    NSView *_presetDoc,*_panes[PANE_COUNT];
    NSInteger _pane;
    NSTextField *_loginHelp;
    NSLayoutConstraint *_presetListHeight,*_shortcutListHeight;
    NSArray<NSNumber *> *_displayedSlots;
    NSTextField *_modeSummary[2];
    NSMutableArray<NSMutableDictionary *> *_prefs;
    NSMutableData *_profileData,*_readyData,*_bindingData;
    Profile *_profiles;
    bool *_ready;
    Jack *_binding,_stable;
    int _slotCount;
    RouteGate _route;
    BOOL _armed,_sleeping;
    int _manual,_active;
    AudioDeviceID _observedOutput;
    AudioObjectPropertyListenerBlock _routeWatch,_jackWatch;
    dispatch_queue_t _listenerQueue;
    unsigned _watchMask,_systemMask;
    BOOL _terminating;
    Preflight _preflight;
    unsigned long _priorCallbacks,_preflightSignal;
    NSTimeInterval _wetStarted,_lastCallback;
    unsigned long _wetOutputAtStart;
    NSString *_fault,*_badgeName;
    JPEngine *_engine;
    NSTimer *_fallback,*_settle,*_watchdog;
    NSTextField *_shortcutNote;
    NSMutableDictionary<NSNumber *,NSTextField *> *_keyView;
    NSMutableDictionary<NSNumber *,NSButton *> *_keyEdit,*_keyClear;
    NSMutableDictionary<NSNumber *,NSString *> *_shortcutLabels;
    NSScrollView *_shortcutScroll;
    NSArray<NSNumber *> *_displayedShortcutActions;
    NSMutableData *_shortcutData,*_hotData,*_heldData,*_hotErrorData;
    JPShortcut *_shortcuts;
    EventHotKeyRef *_hot;
    unsigned _shortcutCount;
    EventHandlerRef _hotHandler;
    bool *_held,*_hotError;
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
    NSString *_pendingUpdate; // Found by the daily check, not shown yet.
    BOOL _installingUpdate;
#endif
}
- (void)resizeSlotState:(int)count {
    _slotCount=count;
    if(!_profileData) { _profileData=[NSMutableData new]; _readyData=[NSMutableData new]; _bindingData=[NSMutableData new]; }
    _profileData.length=(size_t)count*sizeof(*_profiles); _profiles=_profileData.mutableBytes;
    _readyData.length=(size_t)count*sizeof(*_ready); _ready=_readyData.mutableBytes;
    _bindingData.length=(size_t)count*sizeof(*_binding); _binding=_bindingData.mutableBytes;
}
- (void)ensureImportSlot {
    if(peq_next_import_slot(_ready,(size_t)_slotCount)!=(size_t)_slotCount) return;
    [_prefs addObject:JPProfileRow(nil,(NSUInteger)_slotCount)];
    [self resizeSlotState:_slotCount+1];
    if(_shortcuts) [self resizeShortcutState];
}
- (void)loadPrefs {
    NSUserDefaults *d=NSUserDefaults.standardUserDefaults;
    NSArray *saved=JPStoredProfiles(d);
    _prefs=[NSMutableArray array];
    [self resizeSlotState:(int)MAX((NSUInteger)JP_LEGACY_PRESET_COUNT,saved.count)];
    for(int i=0;i<_slotCount;i++) {
        NSMutableDictionary *v=JPProfileRow(saved,(NSUInteger)i); [_prefs addObject:v];
        NSString *text=[v[@"settings"] isKindOfClass:NSString.class]?v[@"settings"]:nil;
        _ready[i]=text && peq_parse(text.UTF8String,&_profiles[i],NULL,0);
        NSInteger b=[v[@"mode"] isKindOfClass:NSNumber.class]?[v[@"mode"] integerValue]:0;
        _binding[i]=(b==JACK_LOW || b==JACK_HIGH)?(Jack)b:JACK_UNKNOWN;
    }
    [self ensureImportSlot];
}
- (void)save { [NSUserDefaults.standardUserDefaults setObject:_prefs forKey:@"ProfilesV2"]; }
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
static JPLoginStatus LoginStatus(SMAppServiceStatus status) {
    switch(status) {
        case SMAppServiceStatusNotRegistered: return JPLoginOff;
        case SMAppServiceStatusEnabled: return JPLoginEnabled;
        case SMAppServiceStatusRequiresApproval: return JPLoginNeedsApproval;
        // Also what macOS says about an app that has never been registered, so it must stay
        // possible to turn on. If registering really cannot work, that call says why.
        case SMAppServiceStatusNotFound: return JPLoginOff;
    }
    return JPLoginOff;
}
- (void)refreshLoginItem:(NSNotification *)note {
    (void)note;
    JPLoginStatus status=LoginStatus(SMAppService.mainAppService.status);
    JPLoginCheckState check=JPLoginCheckbox(status);
    _openAtLogin.state=check==JPLoginChecked?NSControlStateValueOn:
        check==JPLoginMixed?NSControlStateValueMixed:NSControlStateValueOff;
    NSString *help=status==JPLoginNeedsApproval?
        @"Waiting for approval in System Settings > Login Items. Click to turn this request off.":
        @"Open Headphoner when you log in to this Mac.";
    _openAtLogin.toolTip=help;
    [_openAtLogin setAccessibilityHelp:help];
    // The checkbox says the ordinary case itself; only a problem needs a line below it.
    _loginHelp.stringValue=help;
    _loginHelp.hidden=status!=JPLoginNeedsApproval;
    [self fitWindow];
}
- (void)toggleLoginItem:(id)sender {
    (void)sender;
    SMAppService *service=SMAppService.mainAppService;
    JPLoginAction action=JPLoginActionForStatus(LoginStatus(service.status));
    NSError *error=nil;
    BOOL changed=YES;
    if(action==JPLoginRegister) changed=[service registerAndReturnError:&error];
    if(action==JPLoginUnregister) changed=[service unregisterAndReturnError:&error];
    [self refreshLoginItem:nil];
    if(action==JPLoginRegister && service.status==SMAppServiceStatusRequiresApproval) {
        NSAlert *alert=[NSAlert new];
        alert.messageText=@"Approve Headphoner in Login Items";
        alert.informativeText=@"Headphoner won't open at login until you allow it in System Settings.";
        [alert addButtonWithTitle:@"Open System Settings"];
        [alert addButtonWithTitle:@"Later"];
        [alert beginSheetModalForWindow:_window completionHandler:^(NSModalResponse response) {
            if(response==NSAlertFirstButtonReturn) [SMAppService openSystemSettingsLoginItems];
        }];
    } else if(!changed) {
        NSAlert *alert=[NSAlert new];
        alert.messageText=@"Couldn't change Open at Login";
        alert.informativeText=error.localizedDescription ?: @"macOS did not update the login item.";
        [alert addButtonWithTitle:@"OK"];
        [alert beginSheetModalForWindow:_window completionHandler:nil];
    }
}
- (void)showWindow:(id)sender { (void)sender; [self refreshLoginItem:nil]; [self showUserWindow:_window]; }
- (void)showPresets:(id)sender { [self selectPane:PANE_PRESETS]; [self showWindow:sender]; }
- (void)showPaneFromMenu:(NSMenuItem *)item { [self selectPane:item.tag]; [self showWindow:item]; }
- (void)applicationDidFinishLaunching:(NSNotification *)n {
    (void)n;
    _openUserWindows=[NSMutableSet set];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(userWindowWillClose:)
        name:NSWindowWillCloseNotification object:nil];
    _engine=[JPEngine new]; _manual=_active=-1;
#ifdef JP_SPARKLE
    // Settings reads its choices, so it exists before the window. It starts at the end.
    _updates=[[SPUStandardUpdaterController alloc] initWithStartingUpdater:NO updaterDelegate:self userDriverDelegate:self];
#endif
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
    for(int i=0;i<_slotCount;i++) if(_ready[i]) { anyReady=YES; break; }
    if(!anyReady && ![NSUserDefaults.standardUserDefaults boolForKey:@"OnboardingDoneV1"]) [self showOnboarding:nil];
    else [self showWindow:nil];
#ifdef JP_SPARKLE
    [_updates startUpdater];
#endif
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
    NSMenu *bar=[NSMenu new],*app=[NSMenu new],*edit=[[NSMenu alloc] initWithTitle:@"Edit"],
        *view=[[NSMenu alloc] initWithTitle:@"View"],*win=[[NSMenu alloc] initWithTitle:@"Window"];
    [app addItemWithTitle:@"About Headphoner" action:@selector(orderFrontStandardAboutPanel:) keyEquivalent:@""];
#ifdef JP_SPARKLE
    [app addItemWithTitle:@"Check for Updates…" action:@selector(checkForUpdates:) keyEquivalent:@""].target=self;
#endif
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
    for(int i=0;i<PANE_COUNT;i++) {
        NSMenuItem *pane=[view addItemWithTitle:PaneNames[i] action:@selector(showPaneFromMenu:) keyEquivalent:[NSString stringWithFormat:@"%d",i+1]];
        pane.target=self; pane.tag=i;
    }
    [win addItemWithTitle:@"Close" action:@selector(performClose:) keyEquivalent:@"w"];
    [win addItemWithTitle:@"Minimize" action:@selector(performMiniaturize:) keyEquivalent:@"m"];
    for(NSMenu *m in @[app,edit,view,win]) [bar addItemWithTitle:m.title action:NULL keyEquivalent:@""].submenu=m;
    NSApp.mainMenu=bar; NSApp.windowsMenu=win;
}
- (NSStackView *)presetColumns:(NSArray<NSView *> *)views {
    const CGFloat widths[]={48,34,218,152,88};
    for(NSUInteger i=0;i<views.count;i++) [views[i].widthAnchor constraintEqualToConstant:widths[i]].active=YES;
    return Stack(NSUserInterfaceLayoutOrientationHorizontal,SelkeaSpace4,views);
}
- (void)rebuildPresetRows {
    const CGFloat rowHeight=36;
    NSView *doc=_presetDoc;
    NSInteger empty=[self firstEmptySlot];
    NSMutableArray<NSNumber *> *display=[NSMutableArray array];
    for(int i=0;i<_slotCount;i++) if(_ready[i]) [display addObject:@(i)];
    [display addObject:@(empty)];
    if([display isEqualToArray:_displayedSlots]) return;
    // The window follows the list up to ten rows; a longer list scrolls.
    _presetListHeight.constant=[NSScrollView frameSizeForContentSize:NSMakeSize(100,MIN(display.count,(NSUInteger)10)*rowHeight)
        horizontalScrollerClass:nil verticalScrollerClass:nil borderType:NSBezelBorder
        controlSize:NSControlSizeRegular scrollerStyle:NSScrollerStyleOverlay].height;
    _displayedSlots=[display copy];
    doc.subviews=@[];
    [doc setFrameSize:NSMakeSize(doc.frame.size.width,display.count*rowHeight)];
    _name=[NSMutableDictionary dictionary]; _info=[NSMutableDictionary dictionary];
    _choose=[NSMutableDictionary dictionary]; _actions=[NSMutableDictionary dictionary]; _presetRows=[NSMutableDictionary dictionary];
    NSInteger rowIndex=0;
    for(NSNumber *key in display) {
        int i=key.intValue;
        NSTextField *num=Label([NSString stringWithFormat:@"%d",i+1],SelkeaTextXs,NSFontWeightMedium);
        num.textColor=NSColor.secondaryLabelColor;
        _name[@(i)]=Label(@"",SelkeaTextMd,NSFontWeightSemibold); _name[@(i)].lineBreakMode=NSLineBreakByTruncatingTail;
        _info[@(i)]=Label(@"",SelkeaTextSm,NSFontWeightRegular); _info[@(i)].textColor=NSColor.secondaryLabelColor;
        _info[@(i)].lineBreakMode=NSLineBreakByTruncatingTail;
        // Independent native radio cells: playback owns selection, not the button action.
        _choose[@(i)]=[NSButton radioButtonWithTitle:@"" target:self action:@selector(choose:)]; _choose[@(i)].tag=i;
        NSView *radioCell=[NSView new]; [radioCell addSubview:_choose[@(i)]]; _choose[@(i)].translatesAutoresizingMaskIntoConstraints=NO;
        [NSLayoutConstraint activateConstraints:@[[_choose[@(i)].centerXAnchor constraintEqualToAnchor:radioCell.centerXAnchor],
           [_choose[@(i)].centerYAnchor constraintEqualToAnchor:radioCell.centerYAnchor],[radioCell.heightAnchor constraintEqualToConstant:26]]];
        _actions[@(i)]=JPButton(@"Import…",self,@selector(presetActionMenu:)); _actions[@(i)].tag=i;
        NSBox *row=[[NSBox alloc] initWithFrame:NSMakeRect(0,rowIndex++*rowHeight,doc.bounds.size.width,rowHeight)];
        row.boxType=NSBoxCustom; row.borderWidth=0; row.contentViewMargins=NSZeroSize;
        row.autoresizingMask=NSViewWidthSizable; [doc addSubview:row]; _presetRows[@(i)]=row;
        NSStackView *cols=[self presetColumns:@[radioCell,num,_name[@(i)],_info[@(i)],_actions[@(i)]]];
        cols.translatesAutoresizingMaskIntoConstraints=NO; [row.contentView addSubview:cols];
        [NSLayoutConstraint activateConstraints:@[[cols.leadingAnchor constraintEqualToAnchor:row.contentView.leadingAnchor constant:13],
           [cols.centerYAnchor constraintEqualToAnchor:row.contentView.centerYAnchor]]];
    }
    [self fitWindow];
}
- (void)buildPresetPane:(NSView *)pane {
    _headline=Label(@"EQ bypassed",SelkeaTextLg,NSFontWeightSemibold);
    _headline.lineBreakMode=NSLineBreakByTruncatingTail;
    [_headline setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    _note=Label(@"",SelkeaTextXs,NSFontWeightRegular); _note.textColor=NSColor.secondaryLabelColor;
    _note.lineBreakMode=NSLineBreakByTruncatingTail;
    [_note setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    _start=JPButton(@"Enable EQ",self,@selector(toggle:));
    NSStackView *header=[self presetColumns:@[Label(@"Active",SelkeaTextXs,NSFontWeightSemibold),[NSView new],
       Label(@"Preset",SelkeaTextXs,NSFontWeightSemibold),Label(@"Auto-switch",SelkeaTextXs,NSFontWeightSemibold),[NSView new]]];
    NSScrollView *scroll=[NSScrollView new]; scroll.hasVerticalScroller=YES; scroll.autohidesScrollers=YES;
    scroll.borderType=NSBezelBorder;
    _presetDoc=[[JPListDocument alloc] initWithFrame:NSMakeRect(0,0,SettingsWidth-2*SelkeaSpace6,36)];
    _presetDoc.autoresizingMask=NSViewWidthSizable; scroll.documentView=_presetDoc;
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
    for(NSView *v in @[_headline,_note,_start,header,scroll,assignHeader,_assign,modes,hint]) {
        v.translatesAutoresizingMaskIntoConstraints=NO; [pane addSubview:v];
    }
    _presetListHeight=[scroll.heightAnchor constraintEqualToConstant:36];
    [NSLayoutConstraint activateConstraints:@[
      [_headline.topAnchor constraintEqualToAnchor:pane.topAnchor constant:SelkeaSpace5],[_headline.leadingAnchor constraintEqualToAnchor:scroll.leadingAnchor],
      [_headline.trailingAnchor constraintLessThanOrEqualToAnchor:_start.leadingAnchor constant:-SelkeaSpace4],
      [_start.trailingAnchor constraintEqualToAnchor:scroll.trailingAnchor],[_start.centerYAnchor constraintEqualToAnchor:_headline.centerYAnchor],
      [_note.topAnchor constraintEqualToAnchor:_headline.bottomAnchor constant:SelkeaSpace2],[_note.leadingAnchor constraintEqualToAnchor:scroll.leadingAnchor],
      [_note.trailingAnchor constraintLessThanOrEqualToAnchor:scroll.trailingAnchor],
      [header.topAnchor constraintEqualToAnchor:_note.bottomAnchor constant:SelkeaSpace5],[header.leadingAnchor constraintEqualToAnchor:scroll.leadingAnchor constant:13],
      [scroll.topAnchor constraintEqualToAnchor:header.bottomAnchor constant:SelkeaSpace3],[scroll.leadingAnchor constraintEqualToAnchor:pane.leadingAnchor constant:SelkeaSpace6],
      [scroll.trailingAnchor constraintEqualToAnchor:pane.trailingAnchor constant:-SelkeaSpace6],_presetListHeight,
      [assignHeader.topAnchor constraintEqualToAnchor:scroll.bottomAnchor constant:SelkeaSpace5],[assignHeader.leadingAnchor constraintEqualToAnchor:scroll.leadingAnchor],
      [_assign.centerYAnchor constraintEqualToAnchor:assignHeader.centerYAnchor],[_assign.trailingAnchor constraintEqualToAnchor:scroll.trailingAnchor],
      [modes.topAnchor constraintEqualToAnchor:assignHeader.bottomAnchor constant:SelkeaSpace4],[modes.leadingAnchor constraintEqualToAnchor:assignHeader.leadingAnchor],
      [hint.topAnchor constraintEqualToAnchor:modes.bottomAnchor constant:SelkeaSpace3],[hint.leadingAnchor constraintEqualToAnchor:assignHeader.leadingAnchor],
      [hint.bottomAnchor constraintEqualToAnchor:pane.bottomAnchor constant:-SelkeaSpace6]]];
}
// One row of the Selkeä form grid: a right-aligned label column, then the control with its help below.
- (NSView *)formRow:(NSString *)title control:(NSControl *)control help:(NSTextField *)help {
    NSView *row=[NSView new];
    NSTextField *label=Label(title,SelkeaTextSm,NSFontWeightMedium); label.alignment=NSTextAlignmentRight;
    NSStackView *field=Stack(NSUserInterfaceLayoutOrientationVertical,SelkeaSpace2,@[control,help]);
    for(NSView *v in @[label,field]) { v.translatesAutoresizingMaskIntoConstraints=NO; [row addSubview:v]; }
    [NSLayoutConstraint activateConstraints:@[
      [label.leadingAnchor constraintEqualToAnchor:row.leadingAnchor],[label.widthAnchor constraintEqualToConstant:SelkeaFormLabelW],
      [label.firstBaselineAnchor constraintEqualToAnchor:control.firstBaselineAnchor],
      [field.leadingAnchor constraintEqualToAnchor:label.trailingAnchor constant:SelkeaSpace5],[field.trailingAnchor constraintEqualToAnchor:row.trailingAnchor],
      [field.topAnchor constraintEqualToAnchor:row.topAnchor],[field.bottomAnchor constraintEqualToAnchor:row.bottomAnchor]]];
    return row;
}
static NSTextField *HelpLabel(NSString *text) {
    NSTextField *x=[NSTextField wrappingLabelWithString:text]; x.selectable=NO;
    x.font=[NSFont systemFontOfSize:SelkeaTextXs]; x.textColor=NSColor.secondaryLabelColor;
    x.preferredMaxLayoutWidth=SettingsWidth-2*SelkeaSpace6-SelkeaFormLabelW-SelkeaSpace5;
    return x;
}
- (void)buildGeneralPane:(NSView *)pane {
    _openAtLogin=[NSButton checkboxWithTitle:@"Open at Login" target:self action:@selector(toggleLoginItem:)];
    _openAtLogin.allowsMixedState=YES;
    _loginHelp=HelpLabel(@"");
    NSMutableArray<NSView *> *rows=[NSMutableArray arrayWithObject:[self formRow:@"Startup" control:_openAtLogin help:_loginHelp]];
#ifdef JP_SPARKLE
    NSBox *rule=[NSBox new]; rule.boxType=NSBoxSeparator; [rows addObject:rule];
    NSButton *automatic=[NSButton checkboxWithTitle:@"Check for updates once a day" target:self action:@selector(toggleAutomaticUpdates:)];
    automatic.state=_updates.updater.automaticallyChecksForUpdates?NSControlStateValueOn:NSControlStateValueOff;
    [rows addObject:[self formRow:@"Updates" control:automatic
        help:HelpLabel(@"Nothing is installed until you agree. If you turn this off, Headphoner goes online only when you ask.")]];
    NSDictionary *info=NSBundle.mainBundle.infoDictionary;
    [rows addObject:[self formRow:@"" control:JPButton(@"Check for Updates…",self,@selector(checkForUpdates:))
        help:HelpLabel([NSString stringWithFormat:@"You have version %@ (build %@).",info[@"CFBundleShortVersionString"],info[@"CFBundleVersion"]])]];
    NSButton *test=[NSButton checkboxWithTitle:@"Offer test versions too" target:self action:@selector(toggleTestVersions:)];
    test.state=[NSUserDefaults.standardUserDefaults boolForKey:TestVersionsKey]?NSControlStateValueOn:NSControlStateValueOff;
    [rows addObject:[self formRow:@"Test versions" control:test
        help:HelpLabel(@"Try new things early. If you turn this off, a test version stays until the next release replaces it.")]];
#endif
    NSStackView *form=Stack(NSUserInterfaceLayoutOrientationVertical,SelkeaSpace6,rows);
    form.translatesAutoresizingMaskIntoConstraints=NO; [pane addSubview:form];
    NSMutableArray<NSLayoutConstraint *> *all=[NSMutableArray arrayWithArray:@[
      [form.topAnchor constraintEqualToAnchor:pane.topAnchor constant:SelkeaSpace6],[form.bottomAnchor constraintEqualToAnchor:pane.bottomAnchor constant:-SelkeaSpace6],
      [form.leadingAnchor constraintEqualToAnchor:pane.leadingAnchor constant:SelkeaSpace6],[form.trailingAnchor constraintEqualToAnchor:pane.trailingAnchor constant:-SelkeaSpace6]]];
    for(NSView *row in rows) [all addObject:[row.widthAnchor constraintEqualToAnchor:form.widthAnchor]];
    [NSLayoutConstraint activateConstraints:all];
}
- (void)buildShortcutPane:(NSView *)pane {
    _shortcutScroll=[NSScrollView new]; _shortcutScroll.hasVerticalScroller=YES; _shortcutScroll.autohidesScrollers=YES;
    _shortcutScroll.drawsBackground=NO;
    _shortcutScroll.translatesAutoresizingMaskIntoConstraints=NO; [pane addSubview:_shortcutScroll];
    _shortcutListHeight=[_shortcutScroll.heightAnchor constraintEqualToConstant:36];
    [NSLayoutConstraint activateConstraints:@[[_shortcutScroll.topAnchor constraintEqualToAnchor:pane.topAnchor],
        [_shortcutScroll.leadingAnchor constraintEqualToAnchor:pane.leadingAnchor],
        [_shortcutScroll.trailingAnchor constraintEqualToAnchor:pane.trailingAnchor],
        [_shortcutScroll.bottomAnchor constraintEqualToAnchor:pane.bottomAnchor],_shortcutListHeight]];
}
- (void)buildWindow {
    NSWindow.allowsAutomaticWindowTabbing=NO;
    _window=[[JPWindow alloc] initWithContentRect:NSMakeRect(0,0,SettingsWidth,400)
       styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskMiniaturizable backing:NSBackingStoreBuffered defer:NO];
    _window.releasedWhenClosed=NO;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(windowResigned:) name:NSWindowDidResignKeyNotification object:_window];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(refreshLoginItem:)
        name:NSWindowDidBecomeKeyNotification object:_window];
    NSToolbar *bar=[[NSToolbar alloc] initWithIdentifier:@"settings"];
    bar.delegate=self; bar.allowsUserCustomization=NO; bar.displayMode=NSToolbarDisplayModeIconAndLabel;
    _window.toolbarStyle=NSWindowToolbarStylePreference; _window.toolbar=bar;
    NSView *root=_window.contentView;
    for(int i=0;i<PANE_COUNT;i++) {
        NSView *pane=_panes[i]=[NSView new];
        pane.translatesAutoresizingMaskIntoConstraints=NO; [root addSubview:pane];
        // No bottom constraint: the pane keeps its own height while the window animates to it.
        [NSLayoutConstraint activateConstraints:@[[pane.topAnchor constraintEqualToAnchor:root.topAnchor],
            [pane.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],[pane.widthAnchor constraintEqualToConstant:SettingsWidth]]];
    }
    [self buildGeneralPane:_panes[PANE_GENERAL]];
    [self buildPresetPane:_panes[PANE_PRESETS]];
    [self buildShortcutPane:_panes[PANE_SHORTCUTS]];
    NSString *last=[NSUserDefaults.standardUserDefaults stringForKey:PaneKey];
    NSInteger pane=PANE_PRESETS;
    for(int i=0;i<PANE_COUNT;i++) if([PaneIDs[i] isEqualToString:last]) pane=i;
    [self selectPane:pane];
    [self refreshLoginItem:nil];
    [_window center];
}
- (NSArray<NSToolbarItemIdentifier> *)toolbarAllowedItemIdentifiers:(NSToolbar *)bar {
    (void)bar; return [NSArray arrayWithObjects:PaneIDs count:PANE_COUNT];
}
- (NSArray<NSToolbarItemIdentifier> *)toolbarDefaultItemIdentifiers:(NSToolbar *)bar { return [self toolbarAllowedItemIdentifiers:bar]; }
- (NSArray<NSToolbarItemIdentifier> *)toolbarSelectableItemIdentifiers:(NSToolbar *)bar { return [self toolbarAllowedItemIdentifiers:bar]; }
- (NSToolbarItem *)toolbar:(NSToolbar *)bar itemForItemIdentifier:(NSToolbarItemIdentifier)identifier willBeInsertedIntoToolbar:(BOOL)inserted {
    (void)bar; (void)inserted;
    for(int i=0;i<PANE_COUNT;i++) if([PaneIDs[i] isEqualToString:identifier]) {
        NSToolbarItem *item=[[NSToolbarItem alloc] initWithItemIdentifier:identifier];
        item.label=PaneNames[i]; item.tag=i; item.target=self; item.action=@selector(chooseToolbarPane:);
        item.toolTip=[NSString stringWithFormat:@"%@ (⌘%d)",PaneNames[i],i+1];
        item.image=[NSImage imageWithSystemSymbolName:PaneIcons[i] accessibilityDescription:PaneNames[i]];
        return item;
    }
    return nil;
}
- (void)chooseToolbarPane:(NSToolbarItem *)item { [self selectPane:item.tag]; }
- (void)selectPane:(NSInteger)pane {
    if(pane<0 || pane>=PANE_COUNT || _window.attachedSheet) return;
    if(_recordMonitor) [self finishRecording];
    _pane=pane;
    for(int i=0;i<PANE_COUNT;i++) _panes[i].hidden=i!=pane;
    _window.title=PaneNames[pane]; _window.toolbar.selectedItemIdentifier=PaneIDs[pane];
    [NSUserDefaults.standardUserDefaults setObject:PaneIDs[pane] forKey:PaneKey];
    [self fitWindow];
}
// Give the window the height of the pane it shows, keeping its top edge in place.
- (void)fitWindow {
    NSView *pane=_panes[_pane]; if(!pane) return;
    CGFloat change=ceil(pane.fittingSize.height)-_window.contentView.frame.size.height;
    if(fabs(change)<.5) return;
    NSRect frame=_window.frame; frame.size.height+=change; frame.origin.y-=change;
    BOOL animate=_window.visible && !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    [_window setFrame:frame display:YES animate:animate];
}
- (void)rebuildShortcutRows {
    NSMutableArray<NSNumber *> *actions=[NSMutableArray array];
    for(unsigned i=0;i<_shortcutCount;i++) if(i<JP_LEGACY_SHORTCUT_ACTIONS || _ready[i-1] || _shortcuts[i].set) [actions addObject:@(i)];
    if([actions isEqualToArray:_displayedShortcutActions]) return;
    _displayedShortcutActions=[actions copy];
    NSView *doc=[[JPListDocument alloc] initWithFrame:NSMakeRect(0,0,SettingsWidth,36)];
    doc.autoresizingMask=NSViewWidthSizable;
    _keyView=[NSMutableDictionary dictionary]; _keyEdit=[NSMutableDictionary dictionary]; _keyClear=[NSMutableDictionary dictionary];
    if(!_shortcutNote) {
        _shortcutNote=Label(@"Choose Edit or Clear to change a binding.",SelkeaTextSm,NSFontWeightRegular);
        _shortcutNote.textColor=NSColor.secondaryLabelColor;
    }
    [_shortcutNote removeFromSuperview];
    NSMutableArray *bindings=[NSMutableArray arrayWithObject:_shortcutNote];
    for(NSNumber *action in actions) {
        unsigned i=action.unsignedIntValue;
        NSTextField *label=Label(i?[NSString stringWithFormat:@"Preset %u",i]:@"Toggle EQ",SelkeaTextSm,NSFontWeightMedium);
        label.alignment=NSTextAlignmentRight; [label.widthAnchor constraintEqualToConstant:SelkeaFormLabelW].active=YES;
        _keyView[@(i)]=Label(@"",SelkeaTextSm,NSFontWeightRegular); _keyView[@(i)].font=[NSFont monospacedDigitSystemFontOfSize:SelkeaTextSm weight:NSFontWeightRegular]; [_keyView[@(i)].widthAnchor constraintEqualToConstant:180].active=YES;
        _keyEdit[@(i)]=JPButton(@"Edit",self,@selector(editShortcut:)); _keyEdit[@(i)].tag=i;
        [_keyEdit[@(i)].widthAnchor constraintEqualToConstant:72].active=YES;
        _keyClear[@(i)]=JPButton(@"Clear",self,@selector(clearShortcut:)); _keyClear[@(i)].tag=i;
        NSStackView *row=Stack(NSUserInterfaceLayoutOrientationHorizontal,SelkeaSpace4,@[label,_keyView[@(i)],_keyEdit[@(i)],_keyClear[@(i)]]);
        [row setCustomSpacing:SelkeaSpace5 afterView:label]; [bindings addObject:row];
    }
    NSStackView *ks=Stack(NSUserInterfaceLayoutOrientationVertical,SelkeaRowGap,bindings);
    ks.translatesAutoresizingMaskIntoConstraints=NO; [doc addSubview:ks];
    [NSLayoutConstraint activateConstraints:@[[ks.topAnchor constraintEqualToAnchor:doc.topAnchor constant:SelkeaSpace6],
      [ks.leadingAnchor constraintEqualToAnchor:doc.leadingAnchor constant:SelkeaSpace6]]];
    CGFloat height=ceil(ks.fittingSize.height)+2*SelkeaSpace6;
    [doc setFrameSize:NSMakeSize(SettingsWidth,height)]; _shortcutScroll.documentView=doc;
    _shortcutListHeight.constant=MIN(height,(CGFloat)520); // More presets than fit scroll.
    [self fitWindow];
}
#ifdef JP_SPARKLE
- (void)checkForUpdates:(id)sender {
    if(_terminating || _installingUpdate)return;
    // Also true while a found update waits: Sparkle then brings that one to the front.
    if(!_updates.updater.canCheckForUpdates)return;
    [NSApp activateIgnoringOtherApps:YES];
    [_updates checkForUpdates:sender];
}
- (void)toggleAutomaticUpdates:(NSButton *)box { _updates.updater.automaticallyChecksForUpdates=box.state==NSControlStateValueOn; }
- (void)toggleTestVersions:(NSButton *)box {
    [NSUserDefaults.standardUserDefaults setBool:box.state==NSControlStateValueOn forKey:TestVersionsKey];
}
- (NSSet<NSString *> *)allowedChannelsForUpdater:(SPUUpdater *)updater {
    (void)updater;
    return [NSUserDefaults.standardUserDefaults boolForKey:TestVersionsKey]?[NSSet setWithObject:@"test"]:[NSSet set];
}
// The daily check must not put a window over someone's work: unless Sparkle finds the moment
// right (just launched, or the Mac is idle), the update waits in the menu.
- (BOOL)supportsGentleScheduledUpdateReminders { return YES; }
- (BOOL)standardUserDriverShouldHandleShowingScheduledUpdate:(SUAppcastItem *)update andInImmediateFocus:(BOOL)immediateFocus {
    (void)update; return immediateFocus;
}
- (void)standardUserDriverWillHandleShowingUpdate:(BOOL)handled forUpdate:(SUAppcastItem *)update state:(SPUUserUpdateState *)state {
    (void)state;
    if(!handled) { _pendingUpdate=[update.displayVersionString copy]; [self refresh]; }
}
- (void)standardUserDriverWillFinishUpdateSession { _pendingUpdate=nil; [self refresh]; }
- (void)updater:(SPUUpdater *)updater willInstallUpdate:(SUAppcastItem *)item {
    (void)updater; (void)item;
    _installingUpdate=YES; _armed=NO; _manual=-1;
    [self stopAudio]; [self refresh];
}
- (void)updater:(SPUUpdater *)updater didFinishUpdateCycleForUpdateCheck:(SPUUpdateCheck)check error:(NSError *)error {
    (void)updater; (void)check;
    if(error && _installingUpdate) { _installingUpdate=NO; [self observeRoute]; }
}
#endif
- (void)resizeShortcutState {
    _shortcutCount=(unsigned)_slotCount+1;
    if(!_shortcutData) {
        _shortcutData=[NSMutableData new]; _hotData=[NSMutableData new];
        _heldData=[NSMutableData new]; _hotErrorData=[NSMutableData new];
    }
    _shortcutData.length=_shortcutCount*sizeof(*_shortcuts); _shortcuts=_shortcutData.mutableBytes;
    _hotData.length=_shortcutCount*sizeof(*_hot); _hot=_hotData.mutableBytes;
    _heldData.length=_shortcutCount*sizeof(*_held); _held=_heldData.mutableBytes;
    _hotErrorData.length=_shortcutCount*sizeof(*_hotError); _hotError=_hotErrorData.mutableBytes;
}
- (void)initializeShortcuts {
    _recording=-1;
    _shortcutLabels=[NSMutableDictionary dictionary]; [self resizeShortcutState];
    NSUserDefaults *d=NSUserDefaults.standardUserDefaults;
    NSArray *saved=JPStoredShortcuts(d);
    for(unsigned i=0;i<_shortcutCount;i++) {
        NSString *label=nil;
        _shortcuts[i]=JPReadShortcut(saved,i,&label);
        if(label) _shortcutLabels[@(i)]=label;
    }
    EventTypeSpec types[]={{kEventClassKeyboard,kEventHotKeyPressed},{kEventClassKeyboard,kEventHotKeyReleased}};
    OSStatus s=InstallEventHandler(GetApplicationEventTarget(),JPHandleHotkey,2,types,(__bridge void *)self,&_hotHandler);
    if(s) JPDebug("hotkey handler failed: %d",(int)s);
    [self syncShortcuts];
}
- (void)saveShortcuts {
    NSMutableArray *out=[NSMutableArray array];
    for(unsigned i=0;i<_shortcutCount;i++) {
        JPShortcut h=_shortcuts[i];
        if(!h.set) { [out addObject:@NO]; continue; }
        [out addObject:@{@"key":@(h.key),@"mods":@(h.modifiers),@"label":_shortcutLabels[@(i)]?:@""}];
    }
    [NSUserDefaults.standardUserDefaults setObject:out forKey:@"ShortcutsV2"];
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
    for(unsigned i=0;i<_shortcutCount;i++) {
        if(_recording>=0 || !_shortcuts[i].set || (i && !_ready[i-1])) { [self dropShortcut:i]; continue; }
        if(_hot[i]) continue;
        if(jp_shortcut_conflict(_shortcuts,_shortcutCount,i,_shortcuts[i])>=0) { _hotError[i]=YES; continue; }
        _hotError[i]=[self registerShortcut:i value:_shortcuts[i] target:&_hot[i]]!=noErr;
    }
    [self refreshShortcuts];    // Menu keys and tooltips name the bound shortcuts.
    if(_menu) [self refresh];
}
- (void)hotAction:(unsigned)i pressed:(BOOL)pressed {
    if(i>=_shortcutCount || _terminating || _sleeping)return;
    if(!pressed) { _held[i]=NO; return; }
    if(_held[i] || _recording>=0)return;
    _held[i]=YES;
    if(i==0) [self toggle:nil]; else [self selectSlot:i-1];
}
// The key a global shortcut is bound to, in the form a menu item shows, or nil.
- (NSString *)menuKey:(unsigned)i {
    if(i>=_shortcutCount || !_hot[i])return nil;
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
    return i<_shortcutCount && _hot[i]?[NSString stringWithFormat:@"%@ (%@)",name,[self shortcutLabel:i]]:name;
}
- (NSString *)shortcutLabel:(unsigned)i {
    JPShortcut h=_shortcuts[i]; if(!h.set)return @"Not set";
    if(_shortcutLabels[@(i)].length)return _shortcutLabels[@(i)];
    if(jp_same_shortcut(h,jp_default_shortcut(i))) return [NSString stringWithFormat:@"⌃⌥%@",i==0?@"E":[NSString stringWithFormat:@"%u",i%10]];
    return [NSString stringWithFormat:@"Hardware key %u",h.key];
}
- (void)refreshShortcuts {
    [self rebuildShortcutRows];
    for(unsigned i=0;i<_shortcutCount;i++) {
        NSString *label=[self shortcutLabel:i];
        if((NSInteger)i==_recording)label=@"Press shortcut…";
        else if(_shortcuts[i].set && i && !_ready[i-1]) label=[label stringByAppendingString:@" · empty"];
        else if(_shortcuts[i].set && _hotError[i]) label=[label stringByAppendingString:@" · unavailable"];
        _keyView[@(i)].stringValue=label;
        _keyEdit[@(i)].title=(NSInteger)i==_recording?@"Cancel":@"Edit";
        _keyClear[@(i)].enabled=_shortcuts[i].set;
    }
}
- (void)finishRecording {
    if(_recordMonitor) { [NSEvent removeMonitor:_recordMonitor]; _recordMonitor=nil; }
    _recording=-1; _shortcutNote.stringValue=@"Choose Edit or Clear to change a binding."; [self syncShortcuts];
}
- (void)windowResigned:(NSNotification *)n { (void)n; if(_recording>=0) [self finishRecording]; }
- (void)clearShortcut:(NSButton *)sender {
    unsigned i=(unsigned)sender.tag; if(i>=_shortcutCount)return;
    [self dropShortcut:i]; _shortcuts[i]=(JPShortcut){0}; _shortcutLabels[@(i)]=nil; _hotError[i]=NO;
    [self saveShortcuts]; [self finishRecording];
}
- (void)editShortcut:(NSButton *)sender {
    NSInteger action=sender.tag; if(action<0 || (NSUInteger)action>=_shortcutCount)return;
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
    if(jp_shortcut_conflict(_shortcuts,_shortcutCount,i,candidate)>=0) { _shortcutNote.stringValue=@"That shortcut is assigned to another action in Headphoner."; return; }
    EventHotKeyRef trial=NULL;
    if([self registerShortcut:i value:candidate target:&trial]!=noErr) { _shortcutNote.stringValue=@"That shortcut is unavailable. The previous binding is unchanged."; return; }
    UnregisterEventHotKey(trial);
    NSString *raw=event.charactersIgnoringModifiers.uppercaseString;
    if(!raw.length || [raw rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location!=NSNotFound ||
       ([raw characterAtIndex:0]>=0xf700 && [raw characterAtIndex:0]<=0xf8ff)) raw=[NSString stringWithFormat:@"Key %u",candidate.key];
    _shortcutLabels[@(i)]=[NSString stringWithFormat:@"%@%@%@%@%@",mods&JP_CONTROL?@"⌃":@"",mods&JP_OPTION?@"⌥":@"",mods&JP_SHIFT?@"⇧":@"",mods&JP_COMMAND?@"⌘":@"",raw];
    _shortcuts[i]=candidate; [self saveShortcuts]; [self finishRecording];
}
- (void)renamePreset:(NSMenuItem *)item {
    NSInteger i=item.tag; if(i<0 || i>=_slotCount) return;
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
    if(i<0 || i>=_slotCount) return;
    NSMenu *m=[NSMenu new]; BOOL ready=_ready[i];
    if(ready) [self addPresetAction:m title:@"Rename…" action:@selector(renamePreset:) slot:i];
    if(!ready) [self addPresetAction:m title:@"Choose by Model…" action:@selector(presetImportCatalog:) slot:i];
    [self addPresetAction:m title:ready?@"Replace from File…":@"Import File…" action:@selector(presetImportFile:) slot:i];
    [self addPresetAction:m title:ready?@"Paste Replacement…":@"Paste Text…" action:@selector(presetImportPaste:) slot:i];
    if(ready) {
        if([_prefs[i][@"catalog_source"] isKindOfClass:NSString.class])
            [self addPresetAction:m title:@"Preset Source…" action:@selector(showPresetSource:) slot:i];
        if(_binding[i]!=JACK_UNKNOWN) [self addPresetAction:m title:@"Remove Assignment" action:@selector(removeAssignment:) slot:i];
        [m addItem:NSMenuItem.separatorItem];
        [self addPresetAction:m title:@"Remove Imported Copy…" action:@selector(removePreset:) slot:i];
    }
    [m popUpMenuPositioningItem:nil atLocation:NSMakePoint(0,sender.bounds.size.height+4) inView:sender];
}
- (void)presetImportFile:(NSMenuItem *)item {
    if(item.tag>=0 && item.tag<_slotCount) [self importSlot:item.tag useOnSuccess:NO requiresEmptySlot:!_ready[item.tag]];
}
- (void)presetImportPaste:(NSMenuItem *)item {
    if(item.tag>=0 && item.tag<_slotCount) [self showPaste:item.tag requiresEmptySlot:!_ready[item.tag]];
}
- (BOOL)importText:(NSString *)text source:(NSString *)source slot:(NSInteger)i useOnSuccess:(BOOL)useOnSuccess inWindow:(NSWindow *)window {
    if(i<0 || i>=_slotCount) return NO;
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
    if(_active==i) [self stopAudio];
    if(_manual==i) _manual=-1;
    [self ensureImportSlot]; [self save]; [self syncShortcuts];
    if(useOnSuccess && [self canPlayPreset]) [self selectSlot:i];
    else [self evaluate];
    return YES;
}
- (BOOL)requireEmptyImportSlot:(NSInteger)i inWindow:(NSWindow *)window {
    if(i>=0 && i<_slotCount && i==[self firstEmptySlot] && !_ready[i]) return YES;
    NSAlert *a=[NSAlert new]; a.messageText=@"That preset slot is no longer empty";
    a.informativeText=@"Choose an empty slot from Manage Presets to import your correction.";
    [a beginSheetModalForWindow:window completionHandler:nil];
    return NO;
}
- (void)importSlot:(NSInteger)i useOnSuccess:(BOOL)useOnSuccess requiresEmptySlot:(BOOL)requiresEmptySlot {
    if(i<0 || i>=_slotCount) return;
    if(useOnSuccess) [self showPresets:nil];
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
        _pasteView=[NSTextView new]; _pasteView.font=[NSFont fontWithName:@"Menlo" size:SelkeaTextXs]?:[NSFont systemFontOfSize:SelkeaTextXs];
        scroll.documentView=_pasteView;
        NSButton *ok=JPButton(@"Import",self,@selector(pasteImport:));
        NSButton *cancel=JPButton(@"Cancel",self,@selector(pasteCancel:));
        NSTextField *hint=Label(@"Paste Equalizer APO / AutoEq parametric EQ text (Preamp: and Filter n: lines).",SelkeaTextXs,NSFontWeightRegular);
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
    return (NSInteger)peq_next_import_slot(_ready,(size_t)_slotCount);
}
- (void)showPresetSource:(NSMenuItem *)item {
    NSInteger i=item.tag;
    if(i<0 || i>=_slotCount || !_ready[i] || ![_prefs[i][@"catalog_source"] isKindOfClass:NSString.class]) return;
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
    if(i<0 || i>=_slotCount || !row || ![self requireEmptyImportSlot:i inWindow:_window]) return;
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
    NSString *defaultName=JPDefaultPresetName((NSUInteger)i);
    if([saved[@"name"] isEqual:defaultName]) saved[@"name"]=title;
    saved[@"settings"]=text; saved[@"file"]=@"oratory1990 via OPRA";
    saved[@"catalog_id"]=row[@"id"]; saved[@"catalog_source"]=row[@"source"];
    _profiles[i]=profile; _ready[i]=YES;
    _binding[i]=JACK_UNKNOWN; [saved removeObjectForKey:@"mode"];
    // Adding stores settings only. Never select, re-evaluate the audio route, or arm EQ here.
    [self ensureImportSlot]; [self save]; [self syncShortcuts]; [self refresh];
}
- (void)openCatalogForSlot:(NSInteger)i {
    if(i<0 || i>=_slotCount || _catalogPicker || _window.attachedSheet || ![self requireEmptyImportSlot:i inWindow:_window]) return;
    _catalogPicker=[JPCatalogPicker new];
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
    [_onboardWindow close]; [self showPresets:nil];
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
    [_onboardWindow close]; [self showPresets:nil];
    if(i>=0) [self showPaste:i requiresEmptySlot:YES];
}
- (void)onboardFile:(id)sender {
    (void)sender;
    NSInteger i=[self firstEmptySlot];
    [_onboardWindow close]; [self showPresets:nil];
    if(i>=0) [self importSlot:i useOnSuccess:NO requiresEmptySlot:YES];
}
- (void)onboardSkip:(id)sender {
    (void)sender;
    [NSUserDefaults.standardUserDefaults setBool:YES forKey:@"OnboardingDoneV1"];
    [_onboardWindow close]; [self showPresets:nil];
}
- (void)pasteCancel:(id)sender { (void)sender; _pasteView.string=@""; [_pasteWindow close]; }
- (void)pasteImport:(id)sender {
    (void)sender;
    NSInteger i=_importSlot;
    if(i<0 || i>=_slotCount) return;
    if(_pasteRequiresEmptySlot && ![self requireEmptyImportSlot:i inWindow:_pasteWindow]) return;
    if([self importText:_pasteView.string source:@"Pasted PEQ text" slot:i useOnSuccess:NO inWindow:_pasteWindow]) {
        _pasteView.string=@"";
        [_pasteWindow close];
    }
}
- (NSArray<NSNumber *> *)assignmentSlots:(Jack)mode {
    NSMutableArray<NSNumber *> *slots=[NSMutableArray array];
    for(int i=0;i<_slotCount;i++) if(_binding[i]==mode) [slots addObject:@(i)];
    return slots;
}
- (NSArray<NSString *> *)assignmentNames:(NSArray<NSNumber *> *)slots {
    NSMutableArray<NSString *> *names=[NSMutableArray array];
    for(NSNumber *slot in slots) {
        int i=slot.intValue;
        [names addObject:[NSString stringWithFormat:@"%d · %@",i+1,_prefs[i][@"name"]]];
    }
    return names;
}
- (void)commitAssignment:(NSInteger)i mode:(Jack)mode settings:(NSString *)settings expected:(NSArray<NSNumber *> *)expected previous:(Jack)previous {
    [self observeRoute];
    NSMutableData *snapshot=[NSMutableData dataWithLength:expected.count*sizeof(size_t)];
    size_t *indices=snapshot.mutableBytes;
    for(NSUInteger k=0;k<expected.count;k++) indices[k]=expected[k].unsignedIntegerValue;
    if(i<0 || i>=_slotCount || ![self canPlayPreset] || _stable!=mode || ![settings isEqual:_prefs[i][@"settings"]] ||
       !peq_move_assignment(mode,_binding,_ready,(size_t)_slotCount,(size_t)i,indices,expected.count,previous)) {
        NSAlert *alert=[NSAlert new]; alert.messageText=@"Assignment wasn't changed";
        alert.informativeText=@"The jack mode or presets changed. Check the current mode and try again.";
        [alert beginSheetModalForWindow:_window completionHandler:nil]; return;
    }
    for(int k=0;k<_slotCount;k++) {
        if(_binding[k]!=JACK_UNKNOWN) _prefs[k][@"mode"]=@(_binding[k]);
        else [_prefs[k] removeObjectForKey:@"mode"];
    }
    [self save]; [self evaluate];
}
- (void)confirmAssignment:(NSInteger)i mode:(Jack)mode settings:(NSString *)settings {
    if(i<0 || i>=_slotCount || !_ready[i] || ![settings isEqual:_prefs[i][@"settings"]]) return;
    NSArray<NSNumber *> *expected=[self assignmentSlots:mode];
    NSMutableArray<NSNumber *> *others=[expected mutableCopy]; [others removeObject:@(i)];
    Jack previous=_binding[i];
    if(!others.count && previous==mode) return;
    if(!others.count && previous==JACK_UNKNOWN) {
        [self commitAssignment:i mode:mode settings:settings expected:expected previous:previous]; return;
    }
    NSAlert *ask=[NSAlert new]; ask.messageText=@"Move the auto-switch assignment?";
    NSMutableArray<NSString *> *lines=[NSMutableArray array];
    if(others.count) [lines addObject:[NSString stringWithFormat:@"%@ is currently assigned to %@.",LabelFor(mode),
        [[self assignmentNames:others] componentsJoinedByString:@", "]]];
    if(previous!=JACK_UNKNOWN && previous!=mode) [lines addObject:[NSString stringWithFormat:@"This also clears %@ from the selected preset.",LabelFor(previous)]];
    [lines addObject:[NSString stringWithFormat:@"Assign %@ to %ld · %@ instead?",LabelFor(mode),(long)i+1,_prefs[i][@"name"]]];
    ask.informativeText=[lines componentsJoinedByString:@"\n\n"];
    [ask addButtonWithTitle:@"Move Assignment"]; [ask addButtonWithTitle:@"Cancel"];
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
    for(int i=0;i<_slotCount;i++) if(_ready[i]) {
        NSString *title=[NSString stringWithFormat:@"%d · %@",i+1,_prefs[i][@"name"]];
        [presets addItemWithTitle:title]; [presets itemAtIndex:presets.numberOfItems-1].tag=i; choices[@(i)]=_prefs[i][@"settings"];
    }
    if(!presets.numberOfItems) return;
    NSArray<NSNumber *> *assigned=[self assignmentSlots:mode];
    if(assigned.count==1) {
        for(NSMenuItem *item in presets.itemArray) if(assigned.firstObject.integerValue==item.tag) { [presets selectItem:item]; break; }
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
    NSInteger i=item.tag; if(i<0 || i>=_slotCount || _binding[i]==JACK_UNKNOWN) return;
    _binding[i]=JACK_UNKNOWN; [_prefs[i] removeObjectForKey:@"mode"]; [self save]; [self evaluate];
}
- (void)removePreset:(NSMenuItem *)item {
    NSInteger i=item.tag;
    if(i<0 || i>=_slotCount || !_ready[i])return;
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
    if(i<0 || i>=_slotCount) return;
    if(_ready[i]) [self observeRoute];
    switch(peq_slot_action(_ready[i],[self canPlayPreset])) {
        case SLOT_IMPORT: [self importSlot:i useOnSuccess:YES requiresEmptySlot:NO]; break;
        case SLOT_SELECT: [self selectSlot:i]; break;
        case SLOT_UNAVAILABLE: [self refresh]; break;
    }
}
- (void)selectSlot:(NSInteger)i {
    if(i<0 || i>=_slotCount || !_ready[i]) return;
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
    [_engine stop]; _active=-1; _wetStarted=0; _preflightSignal=0; _wetOutputAtStart=0; _preflight=(Preflight){0};
}
- (void)willSleep:(NSNotification *)n {
    (void)n; _sleeping=YES; memset(_held,0,_heldData.length); [_settle invalidate]; _settle=nil;
    [self stopAudio]; _manual=-1; _stable=JACK_UNKNOWN; route_invalidate(&_route); [self refresh];
}
- (void)didWake:(NSNotification *)n { (void)n; _sleeping=NO; [self observeRoute]; }
- (void)applicationWillTerminate:(NSNotification *)n {
    (void)n; _terminating=YES; [_fallback invalidate]; [_settle invalidate]; [self stopAudio];
    if(_recordMonitor) { [NSEvent removeMonitor:_recordMonitor]; _recordMonitor=nil; }
    for(unsigned i=0;i<_shortcutCount;i++) [self dropShortcut:i];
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
        if(_engine.wet) {
            if(callbacks!=_priorCallbacks) { _priorCallbacks=callbacks; _lastCallback=now; }
            if(_engine.invalidBuffers || now-_lastCallback>1.2) {
                [self abandon:@"The tap did not return supported stereo buffers. Bypassed."]; dirty=YES;
            } else if(_wetStarted && now-_wetStarted>.6) {
                if(signal==_preflightSignal || _engine.outputSignalCallbacks==_wetOutputAtStart) [self abandon:@"Signal stopped during EQ cut-over. Bypassed."];
                else JPDebug("cut-over continued: %s",_engine.bufferSummary.UTF8String);
                _wetStarted=0; dirty=YES;
            }
        } else switch(preflight_step(&_preflight,now,callbacks,signal,_engine.invalidBuffers)) {
            case PREFLIGHT_ENGAGE: {
                NSString *error=nil;
                [self observeRoute];  // Fresh route read before muting the native path.
                if(!_engine.active || ![self canPlayPreset])return;
                JPDebug("preflight ready: %s",_engine.bufferSummary.UTF8String);
                if([_engine engage:&error]) {
                    _wetStarted=now; _preflightSignal=_engine.signalCallbacks; _wetOutputAtStart=_engine.outputSignalCallbacks;
                    _priorCallbacks=callbacks; _lastCallback=now;
                } else [self abandon:error?:@"Could not safely engage EQ. Bypassed."];
                dirty=YES; break;
            }
            // A tap that stops delivering buffers, or an unsupported layout, still ends the wait at once.
            case PREFLIGHT_TAP_DEAD:
            case PREFLIGHT_BAD_BUFFERS:
                [self abandon:@"The tap did not return supported stereo buffers. Bypassed."]; dirty=YES; break;
            case PREFLIGHT_WAIT: break;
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
    int pick=(int)peq_choose(j,_binding,_ready,(size_t)_slotCount,_manual,!_armed || _sleeping || !builtin);
    if(pick==_active) return;
    [self stopAudio];
    if(pick>=0) {
        NSString *why=nil;
        JPDebug("starting unmuted preflight for slot %d (output=%u, %.0f Hz)",pick+1,output,hz);
        if([_engine start:output profile:&_profiles[pick] error:&why]) {
            _active=pick; preflight_begin(&_preflight,NSProcessInfo.processInfo.systemUptime); _priorCallbacks=0; [self startWatchdog];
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
    NSString *name=[NSString stringWithFormat:@"Badge-%@-%d",[style isEqualToString:NSAppearanceNameDarkAqua]?@"dark":@"light",MIN(slot,10)];
    if(slot>10) {
        if(![_badgeName isEqualToString:@"active-high-slot"]) {
            button.image=[NSImage imageWithSystemSymbolName:@"waveform.circle.fill" accessibilityDescription:@"EQ active"];
            _badgeName=@"active-high-slot";
        }
    } else if(![_badgeName isEqualToString:name]) {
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
    NSString *label=slot?[NSString stringWithFormat:@"Headphoner: EQ active, preset %d, %@",slot,_prefs[_active][@"name"]]:
        _active>=0?@"Headphoner: waiting for audio, EQ off":@"Headphoner: direct playback, EQ off";
    if(![button.toolTip isEqualToString:label]) { button.toolTip=label; [button setAccessibilityLabel:label]; }
}
- (void)refresh {
    BOOL supported=[self canPlayPreset];
    BOOL wet=_active>=0 && _engine.wet;
    _headline.stringValue=wet?[NSString stringWithFormat:@"EQ active: %@",_prefs[_active][@"name"]]:
        _active>=0?@"Waiting for audio · direct audio":_armed?@"EQ armed · direct audio":@"EQ bypassed · direct audio";
    _start.title=_armed?@"Bypass EQ":@"Enable EQ";
    _start.toolTip=[self tip:_start.title action:0];
    NSString *note=_fault?:(_active>=0 && !wet?@"EQ starts with the first sound.":
        !supported?@"Plug in directly and select the built-in output in Sound settings.":nil);
    _note.stringValue=note?[NSString stringWithFormat:@"%@ · %@",LabelFor(_stable),note]:
        [NSString stringWithFormat:@"Built-in headphone jack · %@",LabelFor(_stable)];
    _note.toolTip=_note.stringValue;
    [self updateStatusIcon];
    BOOL anyReady=NO;
    NSArray<NSNumber *> *low=[self assignmentSlots:JACK_LOW], *high=[self assignmentSlots:JACK_HIGH];
    [self rebuildPresetRows];
    for(NSNumber *key in _displayedSlots) {
        int i=key.intValue;
        BOOL ready=_ready[i], selected=wet && _active==i;
        anyReady|=ready;
        NSString *name=_prefs[i][@"name"];
        _name[@(i)].stringValue=ready?name:@"New preset";
        _name[@(i)].textColor=ready?NSColor.labelColor:NSColor.secondaryLabelColor;
        NSString *file=_prefs[i][@"file"]?:@"Imported file";
        _name[@(i)].toolTip=ready?[NSString stringWithFormat:@"%@ · %@ · %zu bands · %+.1f dB preamp",name,file,_profiles[i].count,_profiles[i].preamp]:@"Import a parametric EQ correction into this slot.";
        Jack mode=_binding[i]; NSUInteger assigned=mode==JACK_LOW?low.count:mode==JACK_HIGH?high.count:0;
        _info[@(i)].stringValue=!ready?@"":!assigned?@"Not assigned":
            [NSString stringWithFormat:@"%@%@",LabelFor(mode),assigned>1?@" (manual only)":@""];
        _info[@(i)].toolTip=_info[@(i)].stringValue;
        _choose[@(i)].toolTip=[self tip:[NSString stringWithFormat:@"Apply preset %d: %@",i+1,name] action:(unsigned)i+1];
        [_choose[@(i)] setAccessibilityLabel:ready?[NSString stringWithFormat:@"Apply preset %d, %@",i+1,name]:[NSString stringWithFormat:@"Preset %d is empty",i+1]];
        _choose[@(i)].state=selected?NSControlStateValueOn:NSControlStateValueOff;
        _choose[@(i)].enabled=supported && ready;
        _presetRows[@(i)].fillColor=selected?[NSColor.selectedContentBackgroundColor colorWithAlphaComponent:.10]:NSColor.controlBackgroundColor;
        _actions[@(i)].title=ready?@"⋯":@"Import…";
        _actions[@(i)].toolTip=ready?@"Preset actions":@"Choose by model, import a file, or paste parametric EQ text";
        [_actions[@(i)] setAccessibilityLabel:[NSString stringWithFormat:ready?@"Actions for preset %d":@"Import into preset %d",i+1]];
    }
    for(int k=0;k<2;k++) {
        NSArray<NSNumber *> *slots=k?high:low;
        NSString *summary=!slots.count?@"Not assigned":slots.count>1?@"Multiple presets (manual only)":[self assignmentNames:slots].firstObject;
        _modeSummary[k].stringValue=[NSString stringWithFormat:@"%@: %@",LabelFor(k?JACK_HIGH:JACK_LOW),summary];
        _modeSummary[k].toolTip=_modeSummary[k].stringValue;
    }
    _assign.enabled=anyReady && supported && (_stable==JACK_LOW || _stable==JACK_HIGH);
    _assign.toolTip=_assign.enabled?@"Choose a preset for the current jack mode.":@"Import a preset and connect a supported jack to assign it.";
    [_menu removeAllItems];
    NSMenuItem *item=nil;
#ifdef JP_SPARKLE
    if(_pendingUpdate) {
        [_menu addItemWithTitle:[NSString stringWithFormat:@"Update to %@…",_pendingUpdate] action:@selector(checkForUpdates:) keyEquivalent:@""].target=self;
        [_menu addItem:NSMenuItem.separatorItem];
    }
#endif
    // A settled, explicitly unplugged jack cannot use EQ. Keep the armed state.
    BOOL showToggle=_stable!=JACK_EMPTY;
    if(showToggle) {
        item=[_menu addItemWithTitle:_armed?@"Bypass EQ":@"Enable EQ" action:@selector(toggle:) keyEquivalent:@""];
        item.target=self; [self showKey:0 on:item];
    }
    if(showToggle && anyReady) [_menu addItem:NSMenuItem.separatorItem];
    for(int i=0;i<_slotCount;i++) {
        if(!_ready[i])continue;
        SlotAction action=peq_slot_action(_ready[i],supported);
        NSString *name=[NSString stringWithFormat:@"%d · %@",i+1,_prefs[i][@"name"]];
        item=[_menu addItemWithTitle:name action:@selector(chooseMenuItem:) keyEquivalent:@""];
        item.target=self; item.tag=i; item.enabled=action!=SLOT_UNAVAILABLE; [self showKey:(unsigned)i+1 on:item];
        if(_active==i) item.state=_engine.wet?NSControlStateValueOn:NSControlStateValueMixed;
    }
    if(_menu.numberOfItems && !_menu.itemArray.lastObject.separatorItem) [_menu addItem:NSMenuItem.separatorItem];
    [_menu addItemWithTitle:@"Manage Presets…" action:@selector(showPresets:) keyEquivalent:@""].target=self;
    [_menu addItemWithTitle:@"Settings…" action:@selector(showWindow:) keyEquivalent:@","].target=self;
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
