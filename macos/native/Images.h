#import <AppKit/AppKit.h>
#import <ImageIO/ImageIO.h>

@interface PSImage : NSObject
@property(strong) NSImage *image;
@property(readonly) NSUInteger frameCount;
@property(readonly) NSUInteger repeatCount;
- (NSImage *)frameAtIndex:(NSUInteger)index;
- (NSTimeInterval)delayAtIndex:(NSUInteger)index;
@end

BOOL PSCanOpen(NSURL *url);
NSArray<NSURL *> *PSImagesInFolder(NSURL *folder, NSURL *selected, NSOperation *operation);
PSImage *PSReadImage(NSURL *url, NSUInteger maxSide);
NSDictionary *PSImageProperties(NSURL *url);
NSPanel *PSShowPhotoCard(NSWindow *window, NSURL *url, NSImage *thumbnail, NSSize imageSize, NSDictionary *properties);
void PSScrollPhotoCard(NSPanel *panel, CGFloat delta);
