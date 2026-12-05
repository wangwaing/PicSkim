#import "Canvas.h"
#include <algorithm>
#include <cmath>

@implementation PSCanvas {
    NSTextField *_message;
    NSImage *_pixels;
    NSInteger _rotation;
    NSPoint _pan;
    NSPoint _dragStart;
    NSPoint _dragOrigin;
    BOOL _dragging;
    BOOL _panning;
    BOOL _held;
    BOOL _fit;
    BOOL _suspended;
    NSTimer *_holdTimer;
    NSTimer *_gifTimer;
    NSUInteger _frame;
    NSUInteger _runs;
    NSUInteger _gifGeneration;
    dispatch_queue_t _gifQueue;
    double _pending;
    NSInteger _direction;
    NSTimeInterval _snapTime;
}
- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    _scale = 1;
    _gifQueue = dispatch_queue_create("picskim.gif.frames", DISPATCH_QUEUE_SERIAL);
    _message = [NSTextField wrappingLabelWithString:@""];
    _message.alignment = NSTextAlignmentCenter;
    _message.textColor = NSColor.secondaryLabelColor;
    _message.font = [NSFont systemFontOfSize:17];
    [self addSubview:_message];
    return self;
}
- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstResponder { return YES; }
- (NSSize)orientedSize {
    NSSize size = _decoded.image.size;
    return _rotation % 180 ? NSMakeSize(size.height, size.width) : size;
}
- (NSRect)imageRect {
    NSSize size = self.orientedSize;
    size.width *= _scale; size.height *= _scale;
    return NSMakeRect(NSMidX(self.bounds)+_pan.x-size.width/2, NSMidY(self.bounds)+_pan.y-size.height/2, size.width, size.height);
}
- (void)constrainPan {
    const double x = fmax(0, (self.orientedSize.width * _scale - NSWidth(self.bounds)) / 2);
    const double y = fmax(0, (self.orientedSize.height * _scale - NSHeight(self.bounds)) / 2);
    _pan.x = std::clamp(_pan.x, -x, x);
    _pan.y = std::clamp(_pan.y, -y, y);
}
- (void)drawRect:(NSRect)dirty {
    if (!_pixels) return;
    NSRect rect = [self imageRect];
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext.imageInterpolation = NSImageInterpolationHigh;
    NSAffineTransform *transform = [NSAffineTransform transform];
    [transform translateXBy:NSMidX(rect) yBy:NSMidY(rect)];
    [transform rotateByDegrees:_rotation];
    [transform concat];
    const NSSize size = _decoded.image.size;
    NSRect drawing = NSMakeRect(-size.width*_scale/2,-size.height*_scale/2,size.width*_scale,size.height*_scale);
    [_pixels drawInRect:drawing fromRect:NSZeroRect operation:NSCompositingOperationSourceOver
             fraction:1 respectFlipped:YES hints:nil];
    [NSGraphicsContext restoreGraphicsState];
}
- (void)setFrameSize:(NSSize)size {
    [super setFrameSize:size];
    _message.frame = NSMakeRect(24, size.height/2-35, fmax(0,size.width-48), 70);
    if (_fit && _decoded) [self fit];
    else { [self constrainPan]; self.needsDisplay = YES; }
}
- (void)showMessage:(NSString *)message {
    [self endHold];
    [_gifTimer invalidate];
    ++_gifGeneration;
    _decoded = nil;
    _pixels = nil;
    _message.stringValue = message;
    _message.hidden = NO;
    _pan = NSZeroPoint;
    _scale = 1;
    _snapTime = 0;
    _pending = 0;
    self.needsDisplay = YES;
}
- (void)showImage:(PSImage *)decoded fit:(BOOL)fit {
    [self showMessage:@""];
    _decoded = decoded;
    _pixels = decoded.image;
    _frame = 0;
    _runs = 0;
    _rotation = 0;
    _message.hidden = YES;
    if (fit) [self fit]; else [self actualSize];
    [self scheduleFrame];
}
- (void)suspend:(BOOL)suspended {
    if (_suspended == suspended) return;
    _suspended = suspended;
    ++_gifGeneration;
    if (suspended) {
        [_gifTimer invalidate];
        [self endHold];
    } else [self scheduleFrame];
}
- (void)scheduleFrame {
    if (_suspended || _decoded.frameCount < 2) return;
    const NSUInteger next = (_frame + 1) % _decoded.frameCount;
    if (!next && ++_runs >= _decoded.repeatCount) return;
    PSImage *decoded = _decoded;
    const NSUInteger token = _gifGeneration;
    dispatch_queue_t decoder = _gifQueue;
    __weak PSCanvas *weakSelf = self;
    _gifTimer = [NSTimer timerWithTimeInterval:[decoded delayAtIndex:_frame] repeats:NO block:^(NSTimer *) {
        dispatch_async(decoder, ^{
            NSImage *frame = [decoded frameAtIndex:next];
            dispatch_async(dispatch_get_main_queue(), ^{
                PSCanvas *self = weakSelf;
                if (!self || self->_gifGeneration != token || !frame) return;
                self->_frame = next;
                self->_pixels = frame;
                self.needsDisplay = YES;
                [self scheduleFrame];
            });
        });
    }];
    [NSRunLoop.mainRunLoop addTimer:_gifTimer forMode:NSRunLoopCommonModes];
}
- (void)fit {
    if (!_decoded) return;
    _fit = YES;
    NSSize size = self.orientedSize;
    _scale = std::clamp(fmin(NSWidth(self.bounds)/size.width, NSHeight(self.bounds)/size.height), .00001, 1.0);
    _pan = NSZeroPoint;
    self.needsDisplay = YES;
    [_delegate canvasChangedZoom:_scale wheel:NO enlarged:NO snapped:NO];
}
- (void)actualSize {
    if (!_decoded) return;
    _fit = NO;
    _scale = 1;
    _pan = NSZeroPoint;
    self.needsDisplay = YES;
    [_delegate canvasChangedZoom:_scale wheel:NO enlarged:NO snapped:NO];
}
- (void)rotate {
    if (!_decoded) return;
    _rotation = (_rotation+90)%360;
    if (_fit) [self fit];
    else { [self constrainPan]; self.needsDisplay = YES; }
}
- (void)applyZoom:(double)target atPoint:(NSPoint)point wheel:(BOOL)wheel snapped:(BOOL)snapped {
    if (!_decoded || !std::isfinite(target)) return;
    _fit = NO;
    const double previous = _scale;
    _scale = std::clamp(target, 0.02, 16.0);
    NSPoint relative = NSMakePoint(point.x-NSMidX(self.bounds),point.y-NSMidY(self.bounds));
    NSPoint offset = NSMakePoint(relative.x + (_pan.x-relative.x)*_scale/previous,
                                 relative.y + (_pan.y-relative.y)*_scale/previous);
    [_delegate canvasChangedZoom:_scale wheel:wheel enlarged:_scale>previous snapped:snapped];
    _pan = offset;
    [self constrainPan];
    self.needsDisplay = YES;
}
- (void)zoomBy:(double)factor {
    [self applyZoom:_scale*factor atPoint:NSMakePoint(NSMidX(self.bounds),NSMidY(self.bounds)) wheel:NO snapped:NO];
}
- (void)scrollWheel:(NSEvent *)event {
    if (!_decoded) return;
    if (_held) { [_delegate canvasScrollInfo:event.scrollingDeltaY]; return; }
    double delta = event.scrollingDeltaY;
    if (delta == 0) return;
    double movement = delta * (event.hasPreciseScrollingDeltas ? 0.0025 : 0.18232);
    const NSInteger direction = movement>0 ? 1 : -1;
    const NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    if (_snapTime && direction==_direction) {
        _pending += movement;
        if (now-_snapTime<.125 && fabs(_pending)<.14) return;
        movement = _pending;
    }
    _pending = 0; _snapTime = 0;
    const double target = std::clamp(_scale * exp(std::clamp(movement,-2.0,2.0)),.02,16.0);
    const double tick = direction>0 ? (floor(_scale*10+.000001)+1)/10 : (ceil(_scale*10-.000001)-1)/10;
    const BOOL snapped = direction>0 ? target>=tick : target<=tick;
    if (snapped) { _snapTime = now; _direction = direction; }
    [self applyZoom:snapped ? tick : target atPoint:[self convertPoint:event.locationInWindow fromView:nil] wheel:YES snapped:snapped];
}
- (void)resetCursorRects { [self addCursorRect:self.bounds cursor:_panning ? NSCursor.closedHandCursor : NSCursor.arrowCursor]; }
- (void)mouseDown:(NSEvent *)event {
    NSPoint location = [self convertPoint:event.locationInWindow fromView:nil];
    const BOOL onPicture = _decoded && NSPointInRect(location,[self imageRect]);
    if (event.clickCount > 1) {
        [self endHold];
        if (!_decoded) [_delegate canvasOpen];
        else if (onPicture) [_delegate canvasClose];
        return;
    }
    if (!_decoded) return;
    _dragging = NO;
    const BOOL overflow = NSWidth([self imageRect])>NSWidth(self.bounds)+.5 || NSHeight([self imageRect])>NSHeight(self.bounds)+.5;
    const BOOL command = (event.modifierFlags & NSEventModifierFlagCommand) != 0;
    _panning = overflow && (onPicture || command);
    if (_panning) { [NSCursor.closedHandCursor set]; [self.window invalidateCursorRectsForView:self]; }
    _dragOrigin = [self.window convertPointToScreen:event.locationInWindow];
    _dragStart = _panning ? _pan : self.window.frame.origin;
    if (onPicture && !command) {
        __weak PSCanvas *weakSelf = self;
        _holdTimer = [NSTimer scheduledTimerWithTimeInterval:.45 repeats:NO block:^(NSTimer *) {
            PSCanvas *self = weakSelf;
            if (!self) return;
            self->_held = YES;
            [self.delegate canvasHold:YES];
        }];
    }
}
- (void)mouseDragged:(NSEvent *)event {
    if (!_decoded || event.clickCount>1 || _held) return;
    const NSPoint mouse = [self.window convertPointToScreen:event.locationInWindow];
    const NSPoint delta = NSMakePoint(mouse.x-_dragOrigin.x,mouse.y-_dragOrigin.y);
    if (!_dragging && hypot(delta.x,delta.y)<4) return;
    _dragging = YES;
    [_holdTimer invalidate];
    if (_panning) {
        _pan = NSMakePoint(_dragStart.x+delta.x,_dragStart.y-delta.y);
        [self constrainPan];
        self.needsDisplay = YES;
    } else if (!(self.window.styleMask&NSWindowStyleMaskFullScreen) && !self.window.zoomed)
        [self.window setFrameOrigin:NSMakePoint(_dragStart.x+delta.x,_dragStart.y+delta.y)];
}
- (void)endHold {
    [_holdTimer invalidate];
    if (_held) { _held = NO; [_delegate canvasHold:NO]; }
    if (_panning) {
        _panning = NO;
        [NSCursor.arrowCursor set];
        [self.window invalidateCursorRectsForView:self];
    }
}
- (void)mouseUp:(NSEvent *)event { [self endHold]; }
- (void)otherMouseDown:(NSEvent *)event {
    if (event.buttonNumber==2 && _decoded) [_delegate canvasClose]; else [super otherMouseDown:event];
}
- (void)cancelOperation:(id)sender { [_delegate canvasEscape]; }
- (void)keyDown:(NSEvent *)event {
    if (event.keyCode==123 || event.keyCode==124) { [_delegate canvasStep:event.keyCode==123 ? -1 : 1]; return; }
    [super keyDown:event];
}
- (NSMenu *)menuForEvent:(NSEvent *)event {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
    NSMenuItem *item = [menu addItemWithTitle:@"在文件夹中显示" action:@selector(reveal:) keyEquivalent:@""];
    item.target = _delegate;
    item.enabled = _decoded != nil;
    return menu;
}
@end
