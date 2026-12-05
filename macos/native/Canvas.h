#import "Images.h"

@protocol PSCanvasDelegate
- (void)canvasChangedZoom:(double)zoom wheel:(BOOL)wheel enlarged:(BOOL)enlarged snapped:(BOOL)snapped;
- (void)canvasOpen;
- (void)canvasClose;
- (void)canvasEscape;
- (void)canvasStep:(NSInteger)delta;
- (void)canvasHold:(BOOL)held;
- (void)canvasScrollInfo:(CGFloat)delta;
@end

@interface PSCanvas : NSView
@property(weak) id<PSCanvasDelegate> delegate;
@property(readonly) double scale;
@property(readonly) NSSize orientedSize;
@property(readonly) PSImage *decoded;
- (void)showImage:(PSImage *)decoded fit:(BOOL)fit;
- (void)showMessage:(NSString *)message;
- (void)fit;
- (void)actualSize;
- (void)rotate;
- (void)zoomBy:(double)factor;
- (void)suspend:(BOOL)suspended;
@end
