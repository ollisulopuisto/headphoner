#import <AppKit/AppKit.h>

typedef NS_ENUM(NSInteger, JPCatalogAction) { JPCatalogCancel=0, JPCatalogAdd, JPCatalogPaste, JPCatalogFile };

@interface JPCatalogPicker : NSObject <NSTableViewDataSource,NSTableViewDelegate,NSSearchFieldDelegate>
- (void)beginForWindow:(NSWindow *)window completion:(void (^)(JPCatalogAction action, NSDictionary *profile))completion;
@end
