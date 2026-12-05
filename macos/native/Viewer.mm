#import "Viewer.h"
#import "Canvas.h"
#import <QuartzCore/QuartzCore.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <algorithm>
#include <cmath>

@interface PSStage : NSView <NSDraggingDestination>
@property(copy) void (^layoutChanged)(void);
@property(copy) void (^pointerChanged)(void);
@property(copy) void (^opened)(NSURL *);
@end
@implementation PSStage {
    NSTrackingArea *_tracking;
}
- (BOOL)isFlipped { return YES; }
- (void)layout { [super layout]; if (_layoutChanged) _layoutChanged(); }
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (_tracking) [self removeTrackingArea:_tracking];
    _tracking = [[NSTrackingArea alloc] initWithRect:NSZeroRect
        options:NSTrackingInVisibleRect|NSTrackingActiveAlways|NSTrackingMouseEnteredAndExited|NSTrackingEnabledDuringMouseDrag
        owner:self userInfo:nil];
    [self addTrackingArea:_tracking];
}
- (void)mouseEntered:(NSEvent *)event { if (_pointerChanged) _pointerChanged(); }
- (void)mouseExited:(NSEvent *)event { if (_pointerChanged) _pointerChanged(); }
- (NSURL *)supportedDrop:(id<NSDraggingInfo>)sender {
    NSArray *urls = [sender.draggingPasteboard readObjectsForClasses:@[NSURL.class]
        options:@{NSPasteboardURLReadingFileURLsOnlyKey:@YES}];
    for (NSURL *url in urls) if (PSCanOpen(url)) return url;
    return nil;
}
- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender {
    return ([self supportedDrop:sender] && (sender.draggingSourceOperationMask&NSDragOperationCopy)) ? NSDragOperationCopy : NSDragOperationNone;
}
- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender {
    NSURL *url = [self supportedDrop:sender];
    if (!url) return NO;
    if (_opened) _opened(url);
    return YES;
}
@end

@interface PSPassiveGlass : NSGlassEffectView
@end
@implementation PSPassiveGlass
- (NSView *)hitTest:(NSPoint)point {
    for (NSView *hit = [super hitTest:point]; hit && hit != self; hit = hit.superview)
        if ([hit isKindOfClass:NSButton.class]) return hit;
    return nil;
}
@end

@interface PSPassiveLabel : NSTextField
@end
@implementation PSPassiveLabel
- (NSView *)hitTest:(NSPoint)point { return nil; }
@end

@interface PSCollection : NSCollectionView
@property(copy) void (^activateItem)(NSIndexPath *);
@property(copy) void (^escape)(void);
@property(copy) void (^step)(NSInteger);
@end
@implementation PSCollection
- (void)mouseDown:(NSEvent *)event {
    if (event.clickCount==2) {
        NSIndexPath *item = [self indexPathForItemAtPoint:[self convertPoint:event.locationInWindow fromView:nil]];
        if (item && _activateItem) { _activateItem(item); return; }
    }
    [super mouseDown:event];
}
- (void)cancelOperation:(id)sender { if (_escape) _escape(); }
- (void)keyDown:(NSEvent *)event {
    if (_step && (event.keyCode==123 || event.keyCode==124)) { _step(event.keyCode==123 ? -1 : 1); return; }
    [super keyDown:event];
}
@end

@interface PSPreviewSurface : NSView
@property(nonatomic) BOOL selected;
@end
@implementation PSPreviewSurface
- (void)drawRect:(NSRect)dirty {
    NSColor *color = self.selected ? NSColor.selectedContentBackgroundColor : NSColor.quaternaryLabelColor;
    [[color colorWithAlphaComponent:self.selected ? .57 : .08] setFill];
    [[NSBezierPath bezierPathWithRoundedRect:self.bounds xRadius:10 yRadius:10] fill];
}
- (void)setSelected:(BOOL)selected { _selected = selected; self.needsDisplay = YES; }
@end

@interface PSPreview : NSCollectionViewItem
@property(strong) NSURL *representedURL;
@property BOOL continuous;
@end
@implementation PSPreview
- (void)loadView {
    NSView *view = [[PSPreviewSurface alloc] initWithFrame:NSMakeRect(0,0,196,176)];
    auto *image = [[NSImageView alloc] initWithFrame:NSMakeRect(8,28,180,140)];
    image.imageScaling = NSImageScaleProportionallyUpOrDown;
    image.autoresizingMask = NSViewWidthSizable|NSViewHeightSizable;
    auto *label = [NSTextField labelWithString:@""];
    label.frame = NSMakeRect(8,4,180,18);
    label.autoresizingMask = NSViewWidthSizable;
    label.alignment = NSTextAlignmentCenter;
    label.lineBreakMode = NSLineBreakByTruncatingMiddle;
    label.textColor = NSColor.secondaryLabelColor;
    [view addSubview:image];
    [view addSubview:label];
    self.view = view;
    self.imageView = image;
    self.textField = label;
}
- (void)setSelected:(BOOL)selected {
    [super setSelected:selected];
    ((PSPreviewSurface *)self.view).selected = selected;
}
@end

@interface PSViewer () <PSCanvasDelegate, NSCollectionViewDataSource, NSCollectionViewDelegateFlowLayout, NSMenuItemValidation>
@end

@implementation PSViewer {
    PSStage *_stage;
    PSCanvas *_canvas;
    NSScrollView *_scroll;
    PSCollection *_collection;
    PSPassiveGlass *_titleBar, *_statusBar, *_hintBar;
    NSTextField *_status;
    PSPassiveLabel *_zoom, *_navigationHint;
    NSButton *_pin, *_prior, *_following, *_folderButton;
    NSOperationQueue *_decode, *_scan, *_previews;
    NSCache<NSString *, NSImage *> *_cache;
    NSMutableDictionary<NSString *, NSValue *> *_sizes;
    NSMutableSet<NSString *> *_pending, *_failed;
    NSPanel *_card;
    NSURL *_directory, *_current, *_loaded, *_requested;
    NSArray<NSURL *> *_files;
    NSString *_notice, *_pendingHint;
    NSOpenPanel *_chooser;
    id _mouseMonitor;
    NSInteger _mode;
    NSUInteger _scanID, _decodeID, _holdID, _previewID;
    BOOL _deferScan, _pinned, _held, _layoutQueued;
    NSTimeInterval _zoomUntil, _pulseUntil, _noticeUntil, _navigationHintUntil;
}
- (instancetype)init {
    self = [super init];
    if (!self) return nil;
    _mode = 0;
    _files = @[];
    _decode = [NSOperationQueue new]; _decode.maxConcurrentOperationCount = 1;
    _decode.qualityOfService = NSQualityOfServiceUserInitiated;
    _scan = [NSOperationQueue new]; _scan.maxConcurrentOperationCount = 1;
    _scan.qualityOfService = NSQualityOfServiceUtility;
    _previews = [NSOperationQueue new]; _previews.maxConcurrentOperationCount = 2;
    _cache = [NSCache new]; _cache.totalCostLimit = 96*1024*1024;
    _sizes = [NSMutableDictionary dictionary]; _pending = [NSMutableSet set]; _failed = [NSMutableSet set];
    _window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,1100,760)
        styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskMiniaturizable|
                  NSWindowStyleMaskResizable|NSWindowStyleMaskFullSizeContentView
        backing:NSBackingStoreBuffered defer:NO];
    _window.delegate = self;
    _window.title = @"影见 PicSkim · 开发版";
    _window.titlebarAppearsTransparent = YES;
    _window.titlebarSeparatorStyle = NSTitlebarSeparatorStyleNone;
    _window.titleVisibility = NSWindowTitleHidden;
    _window.opaque = NO;
    _window.backgroundColor = NSColor.clearColor;
    _window.releasedWhenClosed = NO;
    _window.acceptsMouseMovedEvents = YES;
    _window.contentMinSize = NSMakeSize(215,150);
    _stage = [[PSStage alloc] initWithFrame:_window.contentView.bounds];
    _window.contentView = _stage;
    [_stage registerForDraggedTypes:@[NSPasteboardTypeFileURL]];
    auto *base = [[PSPassiveGlass alloc] initWithFrame:_stage.bounds];
    base.autoresizingMask = NSViewWidthSizable|NSViewHeightSizable;
    base.cornerRadius = 0;
    [_stage addSubview:base];
    _canvas = [[PSCanvas alloc] initWithFrame:_stage.bounds];
    _canvas.autoresizingMask = NSViewWidthSizable|NSViewHeightSizable;
    _canvas.delegate = self;
    [_stage addSubview:_canvas];
    _scroll = [[NSScrollView alloc] initWithFrame:_stage.bounds];
    _scroll.hasVerticalScroller = YES;
    _scroll.autohidesScrollers = YES;
    _scroll.scrollerStyle = NSScrollerStyleOverlay;
    _scroll.drawsBackground = NO;
    _scroll.autoresizingMask = NSViewWidthSizable|NSViewHeightSizable;
    _collection = [[PSCollection alloc] initWithFrame:NSMakeRect(0,0,_stage.bounds.size.width,0)];
    _collection.autoresizingMask = NSViewWidthSizable;
    _collection.backgroundColors = @[NSColor.clearColor];
    _collection.selectable = YES;
    _collection.dataSource = self;
    _collection.delegate = self;
    auto *flow = [NSCollectionViewFlowLayout new];
    flow.minimumInteritemSpacing = 8;
    flow.minimumLineSpacing = 8;
    flow.sectionInset = NSEdgeInsetsMake(8,8,8,8);
    _collection.collectionViewLayout = flow;
    [_collection registerClass:PSPreview.class forItemWithIdentifier:@"image"];
    _scroll.documentView = _collection;
    [_stage addSubview:_scroll];

    __weak PSViewer *weakSelf = self;
    _stage.opened = ^(NSURL *url) { [weakSelf openURL:url]; };
    _stage.layoutChanged = ^{ [weakSelf updateChrome]; };
    _stage.pointerChanged = ^{ [weakSelf updateChrome]; };
    _collection.activateItem = ^(NSIndexPath *item) { [weakSelf selectImageAtIndex:item.item]; };
    _collection.escape = ^{ [weakSelf canvasEscape]; };
    _collection.step = ^(NSInteger delta) { [weakSelf step:delta]; };
    _mouseMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskMouseMoved|NSEventMaskKeyDown handler:^NSEvent *(NSEvent *event) {
        PSViewer *self = weakSelf;
        if (!self || event.window != self.window) return event;
        if (event.type==NSEventTypeMouseMoved) [self updateChrome];
        if (event.type==NSEventTypeKeyDown && event.keyCode==53 && !self->_chooser && !self.window.attachedSheet) {
            [self canvasEscape];
            return nil;
        }
        return event;
    }];

    _titleBar = [self glassBar];
    _statusBar = [self glassBar];
    _status = [NSTextField labelWithString:@""];
    _status.lineBreakMode = NSLineBreakByTruncatingMiddle;
    [_statusBar.contentView addSubview:_status];
    _folderButton = [NSButton buttonWithTitle:@"" target:self action:@selector(openFolderLocation:)];
    _folderButton.bordered = NO;
    _folderButton.image = [NSImage imageWithSystemSymbolName:@"folder" accessibilityDescription:nil];
    _folderButton.imagePosition = NSImageLeading;
    _folderButton.cell.lineBreakMode = NSLineBreakByTruncatingMiddle;
    [_statusBar.contentView addSubview:_folderButton];
    _pin = [self glyph:@"pin" label:@"置顶" action:@selector(togglePin:)];
    _prior = [self glyph:@"chevron.left" label:@"上一张" action:@selector(previous:)];
    _following = [self glyph:@"chevron.right" label:@"下一张" action:@selector(next:)];
    _pin.identifier = @"picskim.glyph.pin"; _prior.identifier = @"picskim.glyph.previous"; _following.identifier = @"picskim.glyph.next";
    _zoom = [PSPassiveLabel labelWithString:@""];
    _zoom.alignment = NSTextAlignmentCenter; _zoom.alphaValue = .86;
    [_stage addSubview:_zoom];
    _navigationHint = [PSPassiveLabel labelWithString:@""];
    _navigationHint.alignment = NSTextAlignmentCenter;
    _navigationHint.lineBreakMode = NSLineBreakByTruncatingTail;
    _navigationHint.font = [NSFont systemFontOfSize:15 weight:NSFontWeightSemibold];
    _navigationHint.textColor = NSColor.labelColor;
    _hintBar = [self glassBar];
    _hintBar.hidden = YES;
    [_hintBar.contentView addSubview:_navigationHint];
    [self restoreFrame];
    [self reset];
    return self;
}
- (void)dealloc { if (_mouseMonitor) [NSEvent removeMonitor:_mouseMonitor]; }
- (void)restoreFrame {
    if ([_window setFrameUsingName:@"Viewer"]) return;
    NSUserDefaults *legacy = [[NSUserDefaults alloc] initWithSuiteName:@"com.lightviewlocal.LightView"];
    NSData *old = [legacy objectForKey:@"windowGeometry"];
    if ([old isKindOfClass:NSData.class] && old.length >= 24) {
        uint32_t values[6]; [old getBytes:values length:sizeof(values)];
        for (auto &value : values) value = CFSwapInt32BigToHost(value);
        if (values[0]==0x01d9d0cb) {
            CGRect frame = CGRectMake((int32_t)values[2], NSMaxY(NSScreen.screens.firstObject.frame)-(int32_t)values[5]-1,
                                      (int32_t)values[4]-(int32_t)values[2]+1, (int32_t)values[5]-(int32_t)values[3]+1);
            for (NSScreen *screen in NSScreen.screens) {
                if (frame.size.width >= 215 && frame.size.height >= 150 && NSContainsRect(screen.visibleFrame,frame)) {
                    [_window setFrame:frame display:NO];
                    return;
                }
            }
        }
    }
    [_window center];
}
- (PSPassiveGlass *)glassBar {
    PSPassiveGlass *bar = [[PSPassiveGlass alloc] initWithFrame:NSZeroRect];
    bar.cornerRadius = 13;
    bar.contentView = [[NSView alloc] initWithFrame:NSZeroRect];
    [_stage addSubview:bar];
    return bar;
}
- (void)setSymbol:(NSString *)name label:(NSString *)label forButton:(NSButton *)button {
    button.image = [[NSImage imageWithSystemSymbolName:name accessibilityDescription:label]
        imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:17 weight:NSFontWeightSemibold]];
    button.accessibilityLabel = label; button.toolTip = label;
}
- (NSButton *)glyph:(NSString *)name label:(NSString *)label action:(SEL)action {
    NSButton *button = [NSButton buttonWithTitle:@"" target:self action:action];
    button.bordered = NO;
    button.wantsLayer = YES;
    button.contentTintColor = NSColor.labelColor;
    button.alphaValue = .83;
    NSShadow *shadow = [NSShadow new];
    shadow.shadowBlurRadius = 3;
    shadow.shadowOffset = NSMakeSize(0,-1);
    shadow.shadowColor = [NSColor colorWithName:nil dynamicProvider:^NSColor *(NSAppearance *appearance) {
        BOOL dark = [[appearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua,NSAppearanceNameDarkAqua]] isEqual:NSAppearanceNameDarkAqua];
        return [NSColor colorWithWhite:dark ? 0 : 1 alpha:.85];
    }];
    button.shadow = shadow;
    [self setSymbol:name label:label forButton:button];
    [_stage addSubview:button];
    return button;
}
- (void)show {
    [_window makeKeyAndOrderFront:nil];
    [_canvas suspend:_canvas.hidden];
    [self updateChrome];
}
- (void)reset {
    ++_scanID; ++_decodeID; ++_previewID; _deferScan = NO;
    [_scan cancelAllOperations]; [_decode cancelAllOperations]; [_previews cancelAllOperations];
    _current = nil; _loaded = nil; _requested = nil; _directory = nil; _files = @[]; _mode = 0;
    _pendingHint = nil; _navigationHintUntil = 0; _zoomUntil = 0;
    [_collection reloadData]; [_cache removeAllObjects]; [_sizes removeAllObjects]; [_failed removeAllObjects]; [_pending removeAllObjects];
    [_canvas showMessage:@"双击打开图片\n\n也可以将图片或文件夹拖到这里"];
    [self canvasHold:NO];
    [self updateMode];
}
- (void)openURL:(NSURL *)url {
    if (!PSCanOpen(url)) { [self alert:@"无法打开" detail:@"请检查文件是否存在，以及影见是否支持该格式。"]; return; }
    if (_chooser) [_chooser cancel:nil];
    url = url.URLByStandardizingPath;
    NSNumber *directory;
    [url getResourceValue:&directory forKey:NSURLIsDirectoryKey error:nil];
    [self reset];
    _window.title = @"影见 PicSkim · 开发版";
    _directory = directory.boolValue ? url : url.URLByDeletingLastPathComponent;
    _files = directory.boolValue ? @[] : @[url];
    [_collection reloadData];
    _current = directory.boolValue ? nil : url;
    _mode = directory.boolValue ? 0 : 1;
    _deferScan = YES;
    [self show];
    [self updateMode];
    if (directory.boolValue) { [_canvas showMessage:@"正在读取文件夹…"]; [self startScan]; }
    else [self loadCurrent];
}
- (void)startScan {
    if (!_deferScan || !_directory) return;
    _deferScan = NO;
    const NSUInteger token = ++_scanID;
    NSURL *folder = _directory, *initial = _current;
    __weak PSViewer *weakSelf = self;
    NSBlockOperation *operation = [NSBlockOperation new];
    __weak NSBlockOperation *weakOperation = operation;
    [operation addExecutionBlock:^{
        NSArray *files = PSImagesInFolder(folder,initial,weakOperation);
        if (weakOperation.cancelled) return;
        dispatch_async(dispatch_get_main_queue(), ^{
            PSViewer *self = weakSelf;
            if (!self || self->_scanID != token) return;
            self->_files = files;
            const BOOL selectFirst = !self->_current;
            if (selectFirst) self->_current = files.firstObject;
            [self->_collection reloadData];
            [self selectCurrent:NO];
            if (!files.count) [self->_canvas showMessage:@"这个文件夹里没有可显示的图片"];
            [self updateMode];
            if (self->_mode==1 && selectFirst) [self loadCurrent];
        });
    }];
    [_scan addOperation:operation];
}
- (void)loadCurrent {
    if (!_current || [_current isEqual:_requested]) return;
    const NSUInteger token = ++_decodeID;
    NSURL *url = _current;
    [_decode cancelAllOperations];
    _requested = nil;
    if ([url isEqual:_loaded]) { [self showPendingNavigationHint]; return; }
    _requested = url;
    if (!_canvas.decoded) [_canvas showMessage:@"正在读取图片…"];
    __weak PSViewer *weakSelf = self;
    NSBlockOperation *operation = [NSBlockOperation new];
    __weak NSBlockOperation *weakOperation = operation;
    [operation addExecutionBlock:^{
        PSImage *image = PSReadImage(url,0);
        if (weakOperation.cancelled) return;
        dispatch_async(dispatch_get_main_queue(), ^{
            PSViewer *self = weakSelf;
            if (!self || self->_decodeID != token || self->_mode!=1) return;
            self->_requested = nil;
            if (image) {
                self->_loaded = url;
                self->_zoomUntil = 0;
                const BOOL fit = [self placeImageWindow:image.image.size];
                [self->_canvas showImage:image fit:fit];
                [self showPendingNavigationHint];
                NSLog(@"PicSkim image displayed: %@ %.0f×%.0f",url.pathExtension.lowercaseString,image.image.size.width,image.image.size.height);
            } else {
                self->_pendingHint = nil;
                NSString *message = [NSString stringWithFormat:@"无法读取图片：%@",url.lastPathComponent];
                if (self->_canvas.decoded) [self showNavigationHint:message];
                else [self->_canvas showMessage:message];
            }
            [self updateChrome];
            [self startScan];
        });
    }];
    [_decode addOperation:operation];
}
- (void)selectCurrent:(BOOL)scroll {
    NSUInteger index = _current ? [_files indexOfObject:_current] : NSNotFound;
    if (index==NSNotFound) return;
    NSIndexPath *path = [NSIndexPath indexPathForItem:index inSection:0];
    _collection.selectionIndexPaths = [NSSet setWithObject:path];
    if (scroll && !_scroll.hidden) {
        [_collection layoutSubtreeIfNeeded];
        NSCollectionViewLayoutAttributes *attributes = [_collection.collectionViewLayout layoutAttributesForItemAtIndexPath:path];
        if (attributes) [_collection scrollRectToVisible:attributes.frame];
    }
}
- (void)selectImageAtIndex:(NSUInteger)index {
    if (index>=_files.count) return;
    _pendingHint = nil;
    _current = _files[index];
    [self setMode:1];
}
- (void)step:(NSInteger)delta {
    if (_files.count<2) return;
    const NSInteger count = _files.count;
    NSInteger index = [_files indexOfObject:_current];
    if (index<0 || index>=count) index=0;
    const NSInteger target = (index+delta+count)%count;
    const BOOL wrapped = index+delta<0 || index+delta>=count;
    _pendingHint = wrapped ? @"重新开始" : target==0 ? @"第一张图" : target==count-1 ? @"最后一张图" : nil;
    _navigationHintUntil = 0;
    _current = _files[target];
    [self selectCurrent:YES];
    if (_mode==1) [self loadCurrent]; else [self showPendingNavigationHint];
    [self updateChrome];
}
- (void)setMode:(NSInteger)mode {
    if (mode<0 || mode>2) return;
    if (mode!=1 && _mode==1) {
        ++_decodeID;
        [_decode cancelAllOperations];
        _requested = nil;
        _pendingHint = nil;
        _navigationHintUntil = 0;
        [self startScan];
        [self canvasHold:NO];
    }
    _mode = mode;
    [self updateMode];
    [self selectCurrent:YES];
    if (mode==1) [self loadCurrent];
}
- (void)updateMode {
    _scroll.hidden = _mode==1 || !_files.count;
    _canvas.hidden = !_scroll.hidden;
    [_canvas suspend:_canvas.hidden || !_window.visible || _window.miniaturized];
    [_window makeFirstResponder:_canvas.hidden ? (NSView *)_collection : _canvas];
    [_collection.collectionViewLayout invalidateLayout];
    [self updateChrome];
    [self requestPreviews];
}
- (BOOL)placeImageWindow:(NSSize)image {
    if (_window.styleMask&NSWindowStyleMaskFullScreen) return YES;
    NSScreen *screen = _window.screen ?: NSScreen.mainScreen;
    if (!screen) return YES;
    NSRect area = screen.visibleFrame;
    double scale = fmin(1, fmin(area.size.width/image.width, area.size.height/image.height));
    NSSize target = NSMakeSize(fmin(area.size.width, fmax(215,round(image.width*scale))),
                              fmin(area.size.height,fmax(150,round(image.height*scale))));
    [_window setFrame:NSMakeRect(NSMidX(area)-target.width/2,NSMidY(area)-target.height/2,target.width,target.height) display:NO];
    return scale<1;
}
- (void)growWindow:(double)scale {
    if ((_window.styleMask&NSWindowStyleMaskFullScreen) || _window.zoomed || !_window.screen) return;
    const NSRect area = _window.screen.visibleFrame;
    NSRect frame = _window.frame;
    const NSSize image = _canvas.orientedSize;
    const double capped = fmin(scale,fmin(area.size.width/image.width,area.size.height/image.height));
    NSSize target = NSMakeSize(fmax(frame.size.width,round(capped*image.width)),fmax(frame.size.height,round(capped*image.height)));
    if (NSEqualSizes(target,frame.size) || target.width>area.size.width || target.height>area.size.height) return;
    frame.origin.y = std::clamp(NSMaxY(frame)-target.height,NSMinY(area),NSMaxY(area)-target.height);
    frame.origin.x = std::clamp(NSMinX(frame),NSMinX(area),NSMaxX(area)-target.width);
    frame.size = target;
    [_window setFrame:frame display:YES];
}
- (void)updateChrome {
    if (!_window.visible || _window.miniaturized) return;
    const NSRect bounds = _stage.bounds;
    NSPoint mouse = [_stage convertPoint:_window.mouseLocationOutsideOfEventStream fromView:nil];
    BOOL inside = NSPointInRect(mouse,bounds) && NSApp.active;
    const BOOL full = (_window.styleMask&NSWindowStyleMaskFullScreen) != 0;
    const CGFloat width = NSWidth(bounds), height = NSHeight(bounds);
    BOOL showTitle = !full && inside && mouse.y<32;
    BOOL showPin = _pinned || (inside && mouse.y<42 && mouse.x>width-51);
    _titleBar.hidden = !showTitle;
    _titleBar.frame = NSMakeRect(0,0,showPin ? fmax(0,width-46) : width,32);
    _titleBar.contentView.frame = _titleBar.bounds;
    for (NSWindowButton kind : {NSWindowCloseButton,NSWindowMiniaturizeButton,NSWindowZoomButton})
        [_window standardWindowButton:kind].hidden = !showTitle && !full;
    _window.titleVisibility = showTitle || full ? NSWindowTitleVisible : NSWindowTitleHidden;
    _pin.hidden = !showPin;
    _pin.frame = NSMakeRect(width-42,0,34,34);
    const BOOL navigable = inside && _mode==1 && _canvas.decoded && !_held && _files.count>1;
    _prior.hidden = !navigable || mouse.x>=50; _prior.frame = NSMakeRect(7,(height-36)/2,36,36);
    _following.hidden = !navigable || mouse.x<width-50; _following.frame = NSMakeRect(width-43,(height-36)/2,36,36);

    const double now = NSProcessInfo.processInfo.systemUptime;
    const BOOL showStatus = (inside && mouse.y>height-42) || now<_noticeUntil;
    _statusBar.hidden = !showStatus;
    _statusBar.frame = NSMakeRect(5,height-38,fmax(0,width-10),34);
    _statusBar.contentView.frame = _statusBar.bounds;
    const CGFloat buttonWidth = _directory ? fmin(width*.4,285) : 0;
    if (showStatus) {
        _folderButton.hidden = _directory==nil;
        _folderButton.title = _directory.lastPathComponent ?: @"";
        _folderButton.toolTip = _directory.path;
        _folderButton.frame = NSMakeRect(width-buttonWidth-18,2,buttonWidth,30);
        _status.frame = NSMakeRect(12,8,fmax(0,width-buttonWidth-33),18);
        NSURL *shown = _mode==1 ? _loaded : _current;
        const NSUInteger index = shown ? [_files indexOfObject:shown] : NSNotFound;
        if (now<_noticeUntil && _notice) _status.stringValue = _notice;
        else if (index!=NSNotFound) {
            NSSize size = _canvas.orientedSize;
            NSString *info = _mode==1 && _canvas.decoded ? [NSString stringWithFormat:@"    %.0f × %.0f    %.0f%%",size.width,size.height,_canvas.scale*100] : @"";
            _status.stringValue = [NSString stringWithFormat:@"%lu / %lu    %@%@",(unsigned long)(index+1),(unsigned long)_files.count,shown.lastPathComponent,info];
        } else _status.stringValue = @"打开图片或文件夹开始浏览";
    }
    _zoom.hidden = _mode!=1 || !_canvas.decoded || _held || now>=_zoomUntil;
    if (!_zoom.hidden) {
        _zoom.stringValue = [NSString stringWithFormat:@"%.0f%%",_canvas.scale*100];
        _zoom.font = [NSFont monospacedDigitSystemFontOfSize:(now<_pulseUntil ? 25 : 16) weight:NSFontWeightSemibold];
        _zoom.frame = NSMakeRect((width-108)/2,height-(showStatus ? 77 : 41),108,32);
    }
    _hintBar.hidden = _navigationHint.hidden = _held || now>=_navigationHintUntil;
    if (!_hintBar.hidden) {
        const CGFloat labelWidth = fmin(width-24,_navigationHint.intrinsicContentSize.width+24);
        _hintBar.frame = NSMakeRect((width-labelWidth)/2,(showTitle ? 36 : 12),labelWidth,30);
        _hintBar.contentView.frame = _hintBar.bounds;
        _navigationHint.frame = NSMakeRect(10,6,labelWidth-20,19);
    }
}
- (void)showPendingNavigationHint {
    if (_pendingHint) [self showNavigationHint:_pendingHint];
    _pendingHint = nil;
}
- (void)showNavigationHint:(NSString *)message {
    _navigationHint.stringValue = message;
    _navigationHintUntil = NSProcessInfo.processInfo.systemUptime+1;
    [self updateChrome];
    __weak PSViewer *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,1010*NSEC_PER_MSEC),dispatch_get_main_queue(),^{ [weakSelf updateChrome]; });
}
- (void)canvasChangedZoom:(double)scale wheel:(BOOL)wheel enlarged:(BOOL)enlarged snapped:(BOOL)snapped {
    if (wheel) {
        if (enlarged && scale>=1) [self growWindow:scale];
        const double now = NSProcessInfo.processInfo.systemUptime;
        _zoomUntil = now+.72;
        if (snapped) _pulseUntil = now+.17;
        __weak PSViewer *weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(.73*NSEC_PER_SEC)),dispatch_get_main_queue(),^{ [weakSelf updateChrome]; });
        if (snapped)
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(.18*NSEC_PER_SEC)),dispatch_get_main_queue(),^{ [weakSelf updateChrome]; });
    }
    [self updateChrome];
}
- (void)canvasHold:(BOOL)held {
    _held = held;
    const NSUInteger token = ++_holdID;
    if (!held) {
        if (_card) { [_window removeChildWindow:_card]; [_card close]; _card = nil; }
        [self updateChrome];
        return;
    }
    NSURL *url = _loaded;
    if (!url) return;
    __weak PSViewer *weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
        NSDictionary *properties = PSImageProperties(url);
        NSImage *preview = PSReadImage(url,144).image;
        dispatch_async(dispatch_get_main_queue(), ^{
            PSViewer *self = weakSelf;
            if (!self || self->_holdID!=token || ![self->_loaded isEqual:url] || !self.window.isKeyWindow) return;
            self->_card = PSShowPhotoCard(self.window,url,preview,self->_canvas.decoded.image.size,properties);
            [self updateChrome];
        });
    });
}
- (void)canvasScrollInfo:(CGFloat)delta { if (_card) PSScrollPhotoCard(_card,delta); }
- (void)canvasOpen { [self showChooser:NO]; }
- (void)canvasStep:(NSInteger)delta { [self step:delta]; }
- (void)canvasClose { [_window performClose:nil]; }
- (void)canvasEscape {
    [self canvasClose];
}
- (void)showNotice:(NSString *)message {
    _notice = message;
    _noticeUntil = NSProcessInfo.processInfo.systemUptime+20;
    [self updateChrome];
    __weak PSViewer *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,20*NSEC_PER_SEC),dispatch_get_main_queue(),^{ [weakSelf updateChrome]; });
}
- (void)alert:(NSString *)title detail:(NSString *)detail {
    NSAlert *alert = [NSAlert new]; alert.messageText = title; alert.informativeText = detail;
    if (_window.visible) [alert beginSheetModalForWindow:_window completionHandler:nil];
    else [alert runModal];
}
- (void)showChooser:(BOOL)folders {
    if (_chooser) { [_chooser makeKeyAndOrderFront:nil]; return; }
    _chooser = [NSOpenPanel openPanel];
    _chooser.canChooseDirectories = folders;
    _chooser.canChooseFiles = !folders;
    _chooser.allowsMultipleSelection = NO;
    _chooser.directoryURL = _directory;
    if (!folders) _chooser.allowedContentTypes = @[UTTypeImage,UTTypeSVG];
    __weak PSViewer *weakSelf = self;
    void (^opened)(NSModalResponse) = ^(NSModalResponse result) {
        PSViewer *self = weakSelf; if (!self) return;
        NSURL *url = result==NSModalResponseOK ? self->_chooser.URL : nil;
        self->_chooser = nil;
        if (url) [self openURL:url];
    };
    if (_window.visible && !_window.miniaturized) [_chooser beginSheetModalForWindow:_window completionHandler:opened];
    else [_chooser beginWithCompletionHandler:opened];
}
- (void)chooseImage:(id)sender { [self showChooser:NO]; }
- (void)chooseFolder:(id)sender { [self showChooser:YES]; }
- (void)previous:(id)sender { [self step:-1]; }
- (void)next:(id)sender { [self step:1]; }
- (void)chooseMode:(id)sender { [self setMode:[sender tag]]; }
- (void)zoomIn:(id)sender { [_canvas zoomBy:1.25]; }
- (void)zoomOut:(id)sender { [_canvas zoomBy:.8]; }
- (void)fit:(id)sender { [_canvas fit]; }
- (void)actualSize:(id)sender { [_canvas actualSize]; }
- (void)rotate:(id)sender { [_canvas rotate]; }
- (void)toggleFullScreen:(id)sender { [_window toggleFullScreen:nil]; }
- (void)togglePin:(id)sender {
    _pinned = !_pinned;
    _window.level = _pinned && !(_window.styleMask&NSWindowStyleMaskFullScreen) ? NSFloatingWindowLevel : NSNormalWindowLevel;
    if (!_pin.hidden && !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
        CATransition *fade = [CATransition animation]; fade.type = kCATransitionFade; fade.duration = .18;
        fade.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        [_pin.layer addAnimation:fade forKey:@"transition"];
    }
    [self setSymbol:_pinned ? @"pin.fill" : @"pin" label:_pinned ? @"取消置顶" : @"置顶" forButton:_pin];
    [self updateChrome];
}
- (void)reveal:(id)sender {
    NSURL *shown = _mode==1 ? _loaded : _current;
    if (shown) [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[shown]];
}
- (void)openFolderLocation:(id)sender { if (_directory) [NSWorkspace.sharedWorkspace openURL:_directory]; }
- (BOOL)validateMenuItem:(NSMenuItem *)item {
    SEL action = item.action;
    if (action==@selector(next:) || action==@selector(previous:)) return _files.count>1;
    if (action==@selector(fit:) || action==@selector(actualSize:) || action==@selector(rotate:) ||
        action==@selector(zoomIn:) || action==@selector(zoomOut:)) return _mode==1 && _canvas.decoded;
    if (action==@selector(reveal:)) return (_mode==1 ? _loaded : _current)!=nil;
    if (action==@selector(chooseMode:)) item.state = item.tag==_mode ? NSControlStateValueOn : NSControlStateValueOff;
    if (action==@selector(togglePin:)) item.state = _pinned ? NSControlStateValueOn : NSControlStateValueOff;
    return YES;
}
- (void)windowWillClose:(NSNotification *)notification {
    [_window saveFrameUsingName:@"Viewer"];
    [_canvas suspend:YES]; [_chooser cancel:nil]; [self reset];
}
- (void)windowDidResize:(NSNotification *)notification {
    [_collection.collectionViewLayout invalidateLayout]; [self updateChrome];
}
- (void)windowDidBecomeKey:(NSNotification *)notification { [self updateChrome]; }
- (void)windowDidResignKey:(NSNotification *)notification { [self canvasHold:NO]; }
- (void)windowDidMiniaturize:(NSNotification *)notification { [_canvas suspend:YES]; }
- (void)windowDidDeminiaturize:(NSNotification *)notification { [_canvas suspend:_canvas.hidden]; [self updateChrome]; }
- (void)windowWillEnterFullScreen:(NSNotification *)notification { _window.level = NSNormalWindowLevel; }
- (void)windowDidExitFullScreen:(NSNotification *)notification {
    _window.level = _pinned ? NSFloatingWindowLevel : NSNormalWindowLevel; [self updateChrome];
}

- (NSInteger)collectionView:(NSCollectionView *)view numberOfItemsInSection:(NSInteger)section { return _files.count; }
- (NSString *)previewKey:(NSURL *)url { return [NSString stringWithFormat:@"%d:%@",_mode==2 ? 1600 : 384,url.path]; }
- (NSCollectionViewItem *)collectionView:(NSCollectionView *)view itemForRepresentedObjectAtIndexPath:(NSIndexPath *)index {
    PSPreview *item = (PSPreview *)[view makeItemWithIdentifier:@"image" forIndexPath:index];
    NSURL *url = _files[index.item];
    item.representedURL = url;
    item.textField.stringValue = url.lastPathComponent;
    item.imageView.image = [_cache objectForKey:[self previewKey:url]];
    return item;
}
- (NSSize)collectionView:(NSCollectionView *)view layout:(NSCollectionViewLayout *)layout sizeForItemAtIndexPath:(NSIndexPath *)index {
    if (_mode!=2) return NSMakeSize(196,176);
    const double width = fmax(100,NSWidth(_scroll.contentView.bounds)-16);
    if (index.item>=_files.count) return NSMakeSize(width,450);
    NSSize size = _sizes[[self previewKey:_files[index.item]]].sizeValue;
    return NSMakeSize(width,size.width>0 ? std::clamp(width*size.height/size.width+30,90.0,12000.0) : 450);
}
- (void)collectionView:(NSCollectionView *)view willDisplayItem:(PSPreview *)item forRepresentedObjectAtIndexPath:(NSIndexPath *)index {
    [self requestPreviewForItem:item];
}
- (void)collectionView:(NSCollectionView *)view didSelectItemsAtIndexPaths:(NSSet<NSIndexPath *> *)paths {
    NSIndexPath *path = paths.anyObject;
    if (path && path.item<_files.count) _current = _files[path.item];
    [self updateChrome];
}
- (void)requestPreviews {
    if (_scroll.hidden) return;
    for (PSPreview *item in _collection.visibleItems) [self requestPreviewForItem:item];
}
- (void)requestPreviewForItem:(PSPreview *)item {
    NSURL *url = item.representedURL;
    if (!url || _scroll.hidden) return;
    NSString *key = [self previewKey:url];
    NSImage *cached = [_cache objectForKey:key];
    if (cached) { item.imageView.image = cached; return; }
    if (_pending.count>=6 || [_pending containsObject:key] || [_failed containsObject:key]) return;
    [_pending addObject:key];
    const NSUInteger token = _previewID;
    const NSUInteger limit = _mode==2 ? 1600 : 384;
    __weak PSViewer *weakSelf = self;
    [_previews addOperationWithBlock:^{
        NSImage *image = PSReadImage(url,limit).image;
        dispatch_async(dispatch_get_main_queue(), ^{
            PSViewer *self = weakSelf;
            if (!self || self->_previewID!=token) return;
            [self->_pending removeObject:key];
            if (image) {
                const NSSize size = image.size;
                [self->_cache setObject:image forKey:key cost:NSUInteger(size.width*size.height*4)];
                BOOL first = self->_sizes[key]==nil;
                self->_sizes[key] = [NSValue valueWithSize:size];
                if (self->_mode==2 && limit==1600 && first && !self->_layoutQueued) {
                    self->_layoutQueued = YES;
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,16*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
                        self->_layoutQueued = NO;
                        if (self->_mode==2) [self->_collection.collectionViewLayout invalidateLayout];
                    });
                }
            } else [self->_failed addObject:key];
            [self requestPreviews];
        });
    }];
}
@end
