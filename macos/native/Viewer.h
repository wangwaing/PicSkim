#import <AppKit/AppKit.h>

@interface PSViewer : NSObject <NSWindowDelegate>
@property(readonly) NSWindow *window;
- (void)show;
- (void)openURL:(NSURL *)url;
- (void)showChooser:(BOOL)folders;
- (void)showNotice:(NSString *)message;
- (void)step:(NSInteger)delta;
- (void)chooseImage:(id)sender;
- (void)chooseFolder:(id)sender;
- (void)previous:(id)sender;
- (void)next:(id)sender;
- (void)chooseMode:(id)sender;
- (void)zoomIn:(id)sender;
- (void)zoomOut:(id)sender;
- (void)fit:(id)sender;
- (void)actualSize:(id)sender;
- (void)rotate:(id)sender;
- (void)toggleFullScreen:(id)sender;
- (void)togglePin:(id)sender;
- (void)reveal:(id)sender;
@end
