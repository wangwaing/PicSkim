#import "Canvas.h"
#include <algorithm>
#include <cmath>

namespace {
enum class Zone { Previous, Next, RotateLeft, RotateRight, ZoomIn, ZoomOut, None };
constexpr Zone zones[] = {Zone::Previous,Zone::Next,Zone::RotateLeft,Zone::RotateRight,Zone::ZoomIn,Zone::ZoomOut};

NSCursor *zoneCursor(Zone zone) {
    static NSArray<NSCursor *> *cursors;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableArray *list = [NSMutableArray array];
        for (NSString *symbol in @[@"arrow.left",@"arrow.right",@"arrow.counterclockwise",@"arrow.clockwise",@"plus",@"minus"]) {
            NSImage *glyph = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:nil];
            if (!glyph) { [list addObject:NSCursor.arrowCursor]; continue; }
            NSImage *ink = [glyph imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPaletteColors:@[NSColor.blackColor]]];
            NSImage *outline = [glyph imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPaletteColors:@[NSColor.whiteColor]]];
            NSImage *image = [NSImage imageWithSize:NSMakeSize(22,22) flipped:NO drawingHandler:^BOOL(NSRect bounds) {
                const CGFloat scale = 15/fmax(ink.size.width,ink.size.height);
                const CGFloat w = ink.size.width*scale, h = ink.size.height*scale;
                const NSRect fill = NSMakeRect(NSMidX(bounds)-w/2,NSMidY(bounds)-h/2,w,h);
                for (NSPoint offset : {NSMakePoint(-1,0),NSMakePoint(1,0),NSMakePoint(0,-1),NSMakePoint(0,1)})
                    [outline drawInRect:NSOffsetRect(fill,offset.x,offset.y)];
                [ink drawInRect:fill];
                return YES;
            }];
            [list addObject:[[NSCursor alloc] initWithImage:image hotSpot:NSMakePoint(11,11)]];
        }
        cursors = [list copy];
    });
    return zone==Zone::None ? NSCursor.arrowCursor : cursors[static_cast<NSUInteger>(zone)];
}
}

@interface PSCanvasMessage : NSTextField
@end
@implementation PSCanvasMessage
- (NSView *)hitTest:(NSPoint)point { return nil; }
@end

@implementation PSCanvas {
    NSTextField *_message;
    NSImage *_pixels;
    NSInteger _rotation;
    NSPoint _pan;
    NSPoint _dragStart;
    NSPoint _dragOrigin;
    NSPoint _lastDrag, _velocity;
    Zone _pressZone;
    NSTimeInterval _lastDragTime, _motionTime;
    BOOL _pressed, _panOnDrag;
    BOOL _dragging;
    BOOL _panning;
    BOOL _held;
    BOOL _fit;
    BOOL _suspended;
    NSTimer *_holdTimer;
    NSTimer *_motionTimer;
    NSTimer *_gifTimer;
    NSUInteger _frame;
    NSUInteger _runs;
    NSUInteger _gifGeneration;
    dispatch_queue_t _gifQueue;
    double _wheelTarget;
    NSInteger _wheelDirection;
    NSTimeInterval _snapUntil, _lastWheel;
}
- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    _scale = 1;
    _gifQueue = dispatch_queue_create("picskim.gif.frames", DISPATCH_QUEUE_SERIAL);
    _message = [PSCanvasMessage wrappingLabelWithString:@""];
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
- (BOOL)imageOverflows {
    NSSize size = self.orientedSize;
    return size.width*_scale>NSWidth(self.bounds)+.001 || size.height*_scale>NSHeight(self.bounds)+.001;
}
- (BOOL)allowsFreePan { return _decoded && _scale<1 && ![self imageOverflows]; }
- (NSSize)panLimits {
    NSSize size = self.orientedSize;
    const CGFloat w = size.width*_scale, h = size.height*_scale;
    const CGFloat width = NSWidth(self.bounds), height = NSHeight(self.bounds);
    if ([self allowsFreePan]) return NSMakeSize(fmax(0,width-w)/2,fmax(0,height-h)/2);
    return NSMakeSize(w>width+.001 ? w/2 : 0,h>height+.001 ? h/2 : 0);
}
- (void)constrainPan {
    const NSSize limits = [self panLimits];
    _pan = NSMakePoint(std::clamp(_pan.x,-limits.width,limits.width),std::clamp(_pan.y,-limits.height,limits.height));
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
    if (!NSEqualSizes(size,self.frame.size)) [self stopMotion];
    [super setFrameSize:size];
    _message.frame = NSMakeRect(24, size.height/2-35, fmax(0,size.width-48), 70);
    if (_fit && _decoded) [self fit];
    else { [self constrainPan]; self.needsDisplay = YES; }
    [self.window invalidateCursorRectsForView:self];
}
- (void)showMessage:(NSString *)message {
    [self endPress];
    [self stopMotion];
    [_gifTimer invalidate];
    ++_gifGeneration;
    _decoded = nil;
    _pixels = nil;
    _message.stringValue = message;
    _message.hidden = NO;
    _pan = NSZeroPoint;
    _scale = 1;
    _lastWheel = 0;
    [self.window invalidateCursorRectsForView:self];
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
    [self.window invalidateCursorRectsForView:self];
    [self scheduleFrame];
}
- (void)suspend:(BOOL)suspended {
    if (_suspended == suspended) return;
    _suspended = suspended;
    ++_gifGeneration;
    if (suspended) {
        [_gifTimer invalidate];
        [self endPress];
        [self stopMotion];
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
    [self stopMotion];
    _lastWheel = 0;
    _fit = YES;
    NSSize size = self.orientedSize;
    _scale = std::clamp(fmin(NSWidth(self.bounds)/size.width, NSHeight(self.bounds)/size.height), .00001, 1.0);
    _pan = NSZeroPoint;
    self.needsDisplay = YES;
    [_delegate canvasChangedZoom:_scale wheel:NO enlarged:NO snapped:NO];
}
- (void)actualSize {
    if (!_decoded) return;
    [self stopMotion];
    _lastWheel = 0;
    _fit = NO;
    _scale = 1;
    _pan = NSZeroPoint;
    self.needsDisplay = YES;
    [_delegate canvasChangedZoom:_scale wheel:NO enlarged:NO snapped:NO];
}
- (void)rotate { [self rotateBy:90]; }
- (void)rotateBy:(NSInteger)degrees {
    if (!_decoded) return;
    [self stopMotion];
    _lastWheel = 0;
    _rotation = (_rotation+degrees+360)%360;
    if (_fit) [self fit];
    else { [self constrainPan]; self.needsDisplay = YES; }
}
- (void)applyZoom:(double)target atPoint:(NSPoint)point wheel:(BOOL)wheel snapped:(BOOL)snapped {
    if (!_decoded || !std::isfinite(target)) return;
    [self stopMotion];
    _fit = NO;
    const double previous = _scale;
    _scale = std::clamp(target, 0.01, 16.0);
    NSPoint relative = NSMakePoint(point.x-NSMidX(self.bounds),point.y-NSMidY(self.bounds));
    NSPoint offset = NSMakePoint(relative.x + (_pan.x-relative.x)*_scale/previous,
                                 relative.y + (_pan.y-relative.y)*_scale/previous);
    [_delegate canvasChangedZoom:_scale wheel:wheel enlarged:_scale>previous snapped:snapped];
    _pan = offset;
    [self constrainPan];
    self.needsDisplay = YES;
}
- (void)zoomBy:(double)factor {
    _lastWheel = 0;
    [self applyZoom:_scale*factor atPoint:NSMakePoint(NSMidX(self.bounds),NSMidY(self.bounds)) wheel:NO snapped:NO];
}
- (void)scrollWheel:(NSEvent *)event {
    if (!_decoded) return;
    const double delta = event.scrollingDeltaY;
    if (_held) { [_delegate canvasScrollInfo:delta]; return; }
    if (!delta || !std::isfinite(delta)) return;
    const NSInteger direction = delta>0 ? 1 : -1;
    const NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    if (!_lastWheel || now-_lastWheel>.35 || direction!=_wheelDirection) {
        _wheelTarget = _scale;
        _snapUntil = 0;
    }
    _lastWheel = now;
    _wheelDirection = direction;
    const double movement = event.hasPreciseScrollingDeltas ? delta*.0025*_scale : delta*.01;
    _wheelTarget = std::clamp(_wheelTarget+movement,.01,16.0);
    if (now<_snapUntil && fabs(_wheelTarget-_scale)<.04) return;

    const double whole = direction>0 ? floor(_wheelTarget*100+.00001) : ceil(_wheelTarget*100-.00001);
    double target = whole/100;
    const double tick = direction>0 ? (floor(_scale*10+.00001)+1)/10 : (ceil(_scale*10-.00001)-1)/10;
    const BOOL snapped = tick>=.1 && (direction>0 ? target>=tick : target<=tick);
    if (snapped) {
        target = tick;
        _wheelTarget = std::clamp(_wheelTarget,tick-.10,tick+.10);
        _snapUntil = now+.125;
    }
    if (direction*(target-_scale)>.000001)
        [self applyZoom:target atPoint:[self convertPoint:event.locationInWindow fromView:nil] wheel:YES snapped:snapped];
}
- (NSRect)rectForZone:(Zone)zone {
    const CGFloat w = NSWidth(self.bounds), h = NSHeight(self.bounds);
    switch (zone) {
    case Zone::Previous:    return NSMakeRect(0,h*.25,w*.20,h*.50);
    case Zone::Next:        return NSMakeRect(w*.80,h*.25,w*.20,h*.50);
    case Zone::RotateLeft:  return NSMakeRect(0,0,w*.20,h*.20);
    case Zone::RotateRight: return NSMakeRect(w*.80,0,w*.20,h*.20);
    case Zone::ZoomIn:      return NSMakeRect(w*.25,0,w*.50,h*.20);
    case Zone::ZoomOut:     return NSMakeRect(w*.25,h*.80,w*.50,h*.20);
    case Zone::None:        return NSZeroRect;
    }
}
- (Zone)zoneAt:(NSPoint)point {
    if (_decoded)
        for (Zone zone : zones)
            if (NSMouseInRect(point,[self rectForZone:zone],YES)) return zone;
    return Zone::None;
}
- (void)resetCursorRects {
    const NSRect visible = self.visibleRect;
    [self addCursorRect:visible cursor:_panning ? NSCursor.closedHandCursor : NSCursor.arrowCursor];
    if (!_decoded || _panning) return;
    for (Zone zone : zones) {
        const NSRect rect = NSIntersectionRect(visible,[self rectForZone:zone]);
        if (!NSIsEmptyRect(rect)) [self addCursorRect:rect cursor:zoneCursor(zone)];
    }
}
- (void)activateZone:(Zone)zone {
    switch (zone) {
    case Zone::Previous: [_delegate canvasStep:-1]; break;
    case Zone::Next: [_delegate canvasStep:1]; break;
    case Zone::RotateLeft: [self rotateBy:-90]; break;
    case Zone::RotateRight: [self rotateBy:90]; break;
    case Zone::ZoomIn:
    case Zone::ZoomOut: {
        _lastWheel = 0;
        const double target = round(_scale*100 + (zone==Zone::ZoomIn ? 10 : -10))/100;
        const BOOL snapped = fmod(round(target*100),10)==0;
        [self applyZoom:target atPoint:NSMakePoint(NSMidX(self.bounds),NSMidY(self.bounds)) wheel:YES snapped:snapped];
        break;
    }
    case Zone::None: break;
    }
}
- (void)mouseDown:(NSEvent *)event {
    [self endPress];
    [self stopMotion];
    const NSPoint location = [self convertPoint:event.locationInWindow fromView:nil];
    const BOOL onPicture = _decoded && NSPointInRect(location,[self imageRect]);
    const Zone zone = [self zoneAt:location];
    if (event.clickCount>1) {
        if (!_decoded) [_delegate canvasOpen];
        else if (onPicture && zone==Zone::None) [_delegate canvasClose];
        return;
    }
    if (!_decoded) return;
    _pressed = YES;
    const BOOL command = (event.modifierFlags & NSEventModifierFlagCommand) != 0;
    _pressZone = command ? Zone::None : zone;
    _panOnDrag = (onPicture || command) && ([self imageOverflows] || [self allowsFreePan]);
    _dragOrigin = [self.window convertPointToScreen:event.locationInWindow];
    _dragStart = _panOnDrag ? _pan : self.window.frame.origin;
    _lastDrag = _dragOrigin;
    _lastDragTime = event.timestamp;
    _velocity = NSZeroPoint;
    if (onPicture && !command) {
        __weak PSCanvas *weakSelf = self;
        _holdTimer = [NSTimer timerWithTimeInterval:.45 repeats:NO block:^(NSTimer *) {
            PSCanvas *self = weakSelf;
            if (!self || !self->_pressed || self->_dragging) return;
            self->_held = YES;
            [self.delegate canvasHold:YES];
        }];
        [NSRunLoop.mainRunLoop addTimer:_holdTimer forMode:NSRunLoopCommonModes];
    }
}
- (void)mouseDragged:(NSEvent *)event {
    if (!_pressed || !_decoded || _held) return;
    const NSPoint mouse = [self.window convertPointToScreen:event.locationInWindow];
    const NSPoint delta = NSMakePoint(mouse.x-_dragOrigin.x,mouse.y-_dragOrigin.y);
    if (!_dragging) {
        if (hypot(delta.x,delta.y)<4) return;
        _dragging = YES;
        [_holdTimer invalidate];
        if (_panOnDrag) {
            _panning = YES;
            _fit = NO;
            [NSCursor.closedHandCursor set];
            [self.window invalidateCursorRectsForView:self];
        }
    }
    if (_panning) {
        _pan = NSMakePoint(_dragStart.x+delta.x,_dragStart.y-delta.y);
        [self constrainPan];
        const double elapsed = fmax(.004,event.timestamp-_lastDragTime);
        const NSPoint speed = NSMakePoint((mouse.x-_lastDrag.x)/elapsed,(_lastDrag.y-mouse.y)/elapsed);
        _velocity = NSMakePoint(std::clamp(speed.x*.7+_velocity.x*.3,-2300.0,2300.0),
                                std::clamp(speed.y*.7+_velocity.y*.3,-2300.0,2300.0));
        _lastDrag = mouse;
        _lastDragTime = event.timestamp;
        self.needsDisplay = YES;
    } else if (!(self.window.styleMask&NSWindowStyleMaskFullScreen) && !self.window.zoomed)
        [self.window setFrameOrigin:NSMakePoint(_dragStart.x+delta.x,_dragStart.y+delta.y)];
}
- (void)endPress {
    [_holdTimer invalidate];
    _holdTimer = nil;
    _pressed = NO;
    _dragging = NO;
    if (_held) { _held = NO; [_delegate canvasHold:NO]; }
    if (_panning) {
        _panning = NO;
        [self.window invalidateCursorRectsForView:self];
    }
}
- (void)mouseUp:(NSEvent *)event {
    if (!_pressed) return;
    const Zone release = [self zoneAt:[self convertPoint:event.locationInWindow fromView:nil]];
    const BOOL clicked = !_dragging && !_held && release==_pressZone;
    const BOOL glide = _panning && [self allowsFreePan] && event.timestamp-_lastDragTime<=.10;
    [self endPress];
    [zoneCursor(release) set];
    if (clicked) [self activateZone:release];
    if (glide) [self startMotion];
}
- (void)stopMotion {
    [_motionTimer invalidate];
    _motionTimer = nil;
    _velocity = NSZeroPoint;
}
- (void)startMotion {
    if (hypot(_velocity.x,_velocity.y)<55 || NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) return;
    _motionTime = NSProcessInfo.processInfo.systemUptime;
    __weak PSCanvas *weakSelf = self;
    _motionTimer = [NSTimer timerWithTimeInterval:1.0/60.0 repeats:YES block:^(NSTimer *timer) {
        PSCanvas *self = weakSelf;
        if (self) [self advanceMotion]; else [timer invalidate];
    }];
    [NSRunLoop.mainRunLoop addTimer:_motionTimer forMode:NSRunLoopCommonModes];
}
- (void)advanceMotion {
    if (_suspended || ![self allowsFreePan]) { [self stopMotion]; return; }
    const NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    const double elapsed = fmin(now-_motionTime,.04);
    _motionTime = now;
    const double damping = exp(-6*elapsed);
    const NSSize limits = [self panLimits];
    auto advance = [elapsed,damping](CGFloat &position,CGFloat &velocity,CGFloat limit) {
        if (limit<=.001) { position=0; velocity=0; return; }
        const double next = position+velocity*(1-damping)/6;
        position = std::clamp(next,-limit,limit);
        velocity *= damping;
        if (next!=position) velocity = -velocity*.27;
        if (fabs(velocity)<12) velocity = 0;
    };
    advance(_pan.x,_velocity.x,limits.width);
    advance(_pan.y,_velocity.y,limits.height);
    self.needsDisplay = YES;
    if (!_velocity.x && !_velocity.y) [self stopMotion];
}
- (void)otherMouseDown:(NSEvent *)event {
    if (event.buttonNumber==2 && _decoded) [_delegate canvasClose]; else [super otherMouseDown:event];
}
- (void)cancelOperation:(id)sender { [_delegate canvasEscape]; }
- (void)keyDown:(NSEvent *)event {
    if (event.keyCode==53) { [self cancelOperation:nil]; return; }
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
