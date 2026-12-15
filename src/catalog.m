#import "catalog.h"
#include "peq.h"

static NSTextField *Text(NSString *value, CGFloat size, BOOL strong) {
    NSTextField *label=[NSTextField labelWithString:value];
    label.font=[NSFont systemFontOfSize:size weight:strong?NSFontWeightSemibold:NSFontWeightRegular];
    label.lineBreakMode=NSLineBreakByTruncatingTail;
    return label;
}
static NSString *Fold(NSString *text) {
    NSLocale *locale=[NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    return [[text stringByFoldingWithOptions:NSCaseInsensitiveSearch|NSDiacriticInsensitiveSearch|NSWidthInsensitiveSearch locale:locale]
        lowercaseStringWithLocale:locale];
}
static NSString *Compact(NSString *folded) {
    return [[folded componentsSeparatedByCharactersInSet:NSCharacterSet.alphanumericCharacterSet.invertedSet] componentsJoinedByString:@""];
}
static NSString *DisplayName(NSDictionary *row) {
    NSString *model=row[@"model"], *brand=row[@"brand"];
    return [Fold(model) hasPrefix:Fold([brand stringByAppendingString:@" "])]?model:[NSString stringWithFormat:@"%@ %@",brand,model];
}
static NSURL *PDFURL(NSString *value) {
    NSURLComponents *url=[NSURLComponents componentsWithString:value];
    if(![url.scheme isEqualToString:@"https"] || ![url.host isEqualToString:@"www.dropbox.com"] || url.user || url.password || url.port || url.fragment ||
        ![url.path.pathExtension.lowercaseString isEqualToString:@"pdf"]) return nil;
    return url.URL;
}
static NSArray<NSDictionary *> *LoadCatalog(void) {
    NSURL *url=[NSBundle.mainBundle URLForResource:@"Oratory1990" withExtension:@"json" subdirectory:@"Catalog"];
    NSNumber *size=nil;
    if(!url || ![url getResourceValue:&size forKey:NSURLFileSizeKey error:NULL] || size.unsignedLongLongValue>2*1024*1024) return @[];
    NSData *bytes=[NSData dataWithContentsOfURL:url];
    if(!bytes.length) return @[];
    id raw=[NSJSONSerialization JSONObjectWithData:bytes options:0 error:NULL];
    if(![raw isKindOfClass:NSDictionary.class] || ![raw[@"schema"] isEqual:@1] ||
        ![raw[@"data_license"] isEqual:@"CC-BY-SA-4.0"] || ![raw[@"profiles"] isKindOfClass:NSArray.class] ||
        [raw[@"profiles"] count]>1000) return @[];
    NSMutableArray *rows=[NSMutableArray array];
    for(id row in raw[@"profiles"]) {
        if(![row isKindOfClass:NSDictionary.class]) continue;
        BOOL valid=YES;
        for(NSString *key in @[@"brand",@"model",@"details",@"author",@"source",@"peq",@"id"]) {
            if(![row[key] isKindOfClass:NSString.class] || ![row[key] length]) { valid=NO; break; }
        }
        if(!valid || ![row[@"author"] isEqualToString:@"oratory1990"] || !PDFURL(row[@"source"])) continue;
        NSMutableDictionary *entry=[row mutableCopy];
        entry[@"title"]=DisplayName(row);
        entry[@"title_folded"]=Fold(entry[@"title"]);
        entry[@"model_folded"]=Fold(entry[@"model"]);
        entry[@"search"]=Fold([NSString stringWithFormat:@"%@ %@",entry[@"title"],row[@"details"]]);
        entry[@"search_compact"]=Compact(entry[@"search"]);
        [rows addObject:entry];
    }
    return rows;
}

@implementation JPCatalogPicker {
    NSInteger _slot;
    NSPanel *_panel;
    NSSearchField *_search;
    NSTextField *_count, *_credit;
    NSTableView *_table;
    NSButton *_add, *_source;
    NSArray<NSDictionary *> *_rows, *_visible;
    NSDictionary *_chosen;
}
- (instancetype)initWithSlot:(NSInteger)slot {
    if((self=[super init])) { _slot=slot; _rows=LoadCatalog(); _visible=_rows; }
    return self;
}
- (void)beginForWindow:(NSWindow *)window completion:(void (^)(JPCatalogAction,NSDictionary *))completion {
    _panel=[[NSPanel alloc] initWithContentRect:NSMakeRect(0,0,620,440) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    _panel.title=@"Add a Headphone Preset"; _panel.releasedWhenClosed=NO;
    NSView *root=_panel.contentView;
    NSTextField *heading=Text(@"Add a headphone preset",20,YES);
    NSTextField *hint=Text(@"Search by brand or model. Check the exact version before adding.",13,NO);
    hint.textColor=NSColor.secondaryLabelColor;
    _search=[NSSearchField new]; _search.placeholderString=@"Brand or model"; _search.delegate=self;
    [_search setAccessibilityLabel:@"Search headphones by brand or model"];
    _count=Text(@"",12,YES); _count.textColor=NSColor.secondaryLabelColor;
    NSScrollView *scroll=[NSScrollView new]; scroll.hasVerticalScroller=YES; scroll.autohidesScrollers=YES; scroll.borderType=NSBezelBorder;
    _table=[NSTableView new]; _table.style=NSTableViewStyleInset; _table.rowHeight=30;
    _table.usesAlternatingRowBackgroundColors=YES; _table.allowsEmptySelection=YES; _table.allowsMultipleSelection=NO;
    [_table setAccessibilityLabel:@"Matching headphone models"];
    NSTableColumn *name=[[NSTableColumn alloc] initWithIdentifier:@"name"]; name.title=@"Headphone"; name.width=392;
    NSTableColumn *variant=[[NSTableColumn alloc] initWithIdentifier:@"variant"]; variant.title=@"Profile"; variant.width=168;
    [_table addTableColumn:name]; [_table addTableColumn:variant]; _table.columnAutoresizingStyle=NSTableViewLastColumnOnlyAutoresizingStyle;
    _table.dataSource=self; _table.delegate=self; scroll.documentView=_table;
    _credit=Text(@"OPRA offline catalog · CC BY-SA 4.0",12,NO); _credit.textColor=NSColor.secondaryLabelColor;
    _source=[NSButton buttonWithTitle:@"Source & License…" target:self action:@selector(showSources:)];
    NSButton *fallback=[NSButton buttonWithTitle:@"Paste or Import a File…" target:self action:@selector(fallbackMenu:)];
    NSButton *cancel=[NSButton buttonWithTitle:@"Cancel" target:self action:@selector(cancel:)]; cancel.keyEquivalent=@"\033";
    _add=[NSButton buttonWithTitle:[NSString stringWithFormat:@"Add to Slot %ld",(long)_slot+1] target:self action:@selector(add:)];
    _add.keyEquivalent=@"\r";
    for(NSView *v in @[heading,hint,_search,_count,scroll,_credit,_source,fallback,cancel,_add]) {
        v.translatesAutoresizingMaskIntoConstraints=NO; [root addSubview:v];
    }
    [NSLayoutConstraint activateConstraints:@[
      [heading.topAnchor constraintEqualToAnchor:root.topAnchor constant:16],[heading.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:18],
      [hint.topAnchor constraintEqualToAnchor:heading.bottomAnchor constant:4],[hint.leadingAnchor constraintEqualToAnchor:heading.leadingAnchor],
      [hint.trailingAnchor constraintLessThanOrEqualToAnchor:root.trailingAnchor constant:-18],
      [_search.topAnchor constraintEqualToAnchor:hint.bottomAnchor constant:12],[_search.leadingAnchor constraintEqualToAnchor:heading.leadingAnchor],
      [_search.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-18],
      [_count.topAnchor constraintEqualToAnchor:_search.bottomAnchor constant:8],[_count.leadingAnchor constraintEqualToAnchor:heading.leadingAnchor],
      [scroll.topAnchor constraintEqualToAnchor:_count.bottomAnchor constant:6],[scroll.leadingAnchor constraintEqualToAnchor:heading.leadingAnchor],
      [scroll.trailingAnchor constraintEqualToAnchor:_search.trailingAnchor],[scroll.bottomAnchor constraintEqualToAnchor:_source.topAnchor constant:-9],
      [_credit.centerYAnchor constraintEqualToAnchor:_source.centerYAnchor],[_credit.leadingAnchor constraintEqualToAnchor:heading.leadingAnchor],
      [_credit.trailingAnchor constraintLessThanOrEqualToAnchor:_source.leadingAnchor constant:-8],[_source.trailingAnchor constraintEqualToAnchor:scroll.trailingAnchor],
      [_source.bottomAnchor constraintEqualToAnchor:_add.topAnchor constant:-13],
      [_add.bottomAnchor constraintEqualToAnchor:root.bottomAnchor constant:-15],[_add.trailingAnchor constraintEqualToAnchor:scroll.trailingAnchor],
      [cancel.trailingAnchor constraintEqualToAnchor:_add.leadingAnchor constant:-8],[cancel.centerYAnchor constraintEqualToAnchor:_add.centerYAnchor],
      [fallback.leadingAnchor constraintEqualToAnchor:heading.leadingAnchor],[fallback.centerYAnchor constraintEqualToAnchor:_add.centerYAnchor]]];
    [self filter]; [_panel setInitialFirstResponder:_search];
    [window beginSheet:_panel completionHandler:^(NSModalResponse response){ completion((JPCatalogAction)response,self->_chosen); }];
}
- (void)filter {
    NSString *raw=_search.stringValue;
    if(raw.length>256) raw=[raw substringWithRange:[raw rangeOfComposedCharacterSequencesForRange:NSMakeRange(0,256)]];
    NSString *query=Fold([raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]);
    NSMutableArray *tokens=[NSMutableArray array];
    for(NSString *token in [query componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet])
        if(token.length) [tokens addObject:@[token,Compact(token)]];
    NSMutableArray *exact=[NSMutableArray array], *prefix=[NSMutableArray array], *matched=[NSMutableArray array];
    for(NSDictionary *row in _rows) {
        NSString *haystack=row[@"search"];
        BOOL match=YES;
        for(NSArray<NSString *> *token in tokens) {
            if(![haystack containsString:token[0]] && (!token[1].length || ![row[@"search_compact"] containsString:token[1]])) { match=NO; break; }
        }
        if(!match) continue;
        NSString *title=row[@"title_folded"], *model=row[@"model_folded"];
        if(query.length && ([title isEqualToString:query] || [model isEqualToString:query])) [exact addObject:row];
        else if(query.length && ([title hasPrefix:query] || [model hasPrefix:query])) [prefix addObject:row];
        else [matched addObject:row];
    }
    [exact addObjectsFromArray:prefix]; [exact addObjectsFromArray:matched]; _visible=exact;
    [_table deselectAll:nil]; [_table reloadData]; if(_visible.count) [_table scrollRowToVisible:0];
    _count.stringValue=!_rows.count?@"Offline catalog unavailable. Paste or import a file instead.":!_visible.count?@"No matching headphones":
       [NSString stringWithFormat:@"%lu %@ · Offline catalog",(unsigned long)_visible.count,_visible.count==1?@"match":@"matches"];
    [self updateSelection];
}
- (void)controlTextDidChange:(NSNotification *)note { (void)note; [self filter]; }
- (NSInteger)numberOfRowsInTableView:(NSTableView *)table { (void)table; return (NSInteger)_visible.count; }
- (NSView *)tableView:(NSTableView *)table viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    (void)table;
    if(row<0 || (NSUInteger)row>=_visible.count) return nil;
    NSDictionary *entry=_visible[row]; BOOL title=[column.identifier isEqualToString:@"name"];
    NSString *text=entry[title?@"title":@"details"];
    NSTextField *view=Text(text,13,title); view.toolTip=text;
    return view;
}
- (NSDictionary *)selected {
    NSInteger i=_table.selectedRow; return i>=0 && (NSUInteger)i<_visible.count?_visible[i]:nil;
}
- (void)updateSelection {
    NSDictionary *selected=[self selected];
    _add.enabled=selected!=nil;
    _credit.stringValue=selected?@"Preset by oratory1990 · via OPRA · CC BY-SA 4.0":@"OPRA offline catalog · CC BY-SA 4.0";
}
- (void)tableViewSelectionDidChange:(NSNotification *)note { (void)note; [self updateSelection]; }
- (void)finish:(JPCatalogAction)action { [_panel.sheetParent endSheet:_panel returnCode:action]; }
- (void)cancel:(id)sender { (void)sender; [self finish:JPCatalogCancel]; }
- (void)add:(id)sender { (void)sender; _chosen=[self selected]; if(_chosen) [self finish:JPCatalogAdd]; }
- (void)paste:(id)sender { (void)sender; [self finish:JPCatalogPaste]; }
- (void)file:(id)sender { (void)sender; [self finish:JPCatalogFile]; }
- (void)showPDF:(id)sender {
    (void)sender; NSDictionary *row=[self selected]; NSURL *url=row?PDFURL(row[@"source"]):nil;
    if(url) [NSWorkspace.sharedWorkspace openURL:url];
}
- (void)showOPRA:(id)sender { (void)sender; [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"https://github.com/opra-project/OPRA"]]; }
- (void)showLicense:(id)sender {
    (void)sender; NSURL *url=[NSBundle.mainBundle URLForResource:@"CC-BY-SA-4.0" withExtension:@"txt" subdirectory:@"Catalog"];
    if(url) [NSWorkspace.sharedWorkspace openURL:url];
}
- (void)showCredits:(id)sender {
    (void)sender; NSURL *url=[NSBundle.mainBundle URLForResource:@"Credits" withExtension:@"txt" subdirectory:@"Catalog"];
    if(url) [NSWorkspace.sharedWorkspace openURL:url];
}
- (void)addMenuItem:(NSString *)title action:(SEL)action to:(NSMenu *)menu {
    [menu addItemWithTitle:title action:action keyEquivalent:@""].target=self;
}
- (void)showSources:(NSButton *)sender {
    NSMenu *menu=[NSMenu new];
    if([self selected]) [self addMenuItem:@"Open Original Preset PDF in Browser" action:@selector(showPDF:) to:menu];
    [self addMenuItem:@"Open OPRA Project in Browser" action:@selector(showOPRA:) to:menu];
    [self addMenuItem:@"View Catalog Credits" action:@selector(showCredits:) to:menu];
    [self addMenuItem:@"View Included License" action:@selector(showLicense:) to:menu];
    [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0,sender.bounds.size.height+4) inView:sender];
}
- (void)fallbackMenu:(NSButton *)sender {
    NSMenu *menu=[NSMenu new];
    [self addMenuItem:@"Paste Text…" action:@selector(paste:) to:menu];
    [self addMenuItem:@"Import File…" action:@selector(file:) to:menu];
    [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0,sender.bounds.size.height+4) inView:sender];
}
@end
