#include "macwindowchrome.h"
#include "macimagecard.h"

#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#include <QAction>
#include <QGuiApplication>
#include <QPointer>
#include <QWidget>
#include <QtMath>

@interface PicSkimGlass : NSGlassEffectView
@end

@implementation PicSkimGlass
- (NSView *)hitTest:(NSPoint)point {
    // Only the controls consume clicks. The glass surfaces leave image gestures to Qt.
    NSView *hit = [super hitTest:point];
    while (hit && hit != self) {
        if ([hit isKindOfClass:NSButton.class])
            return hit;
        hit = hit.superview;
    }
    return nil;
}
@end

@interface PicSkimGlassButton : NSButton {
@public
    QPointer<QAction> command;
}
- (void)runCommand:(id)sender;
@end

@implementation PicSkimGlassButton
- (void)runCommand:(id)sender {
    Q_UNUSED(sender);
    if (command)
        command->trigger();
}
@end

@interface PicSkimZoomLabel : NSTextField
@end

@implementation PicSkimZoomLabel
- (NSView *)hitTest:(NSPoint)point {
    Q_UNUSED(point);
    return nil;
}
@end

@interface PicSkimGlassChrome : NSObject
@property PicSkimGlass *title;
@property PicSkimGlass *status;
@property NSTextField *statusLabel;
@property PicSkimGlassButton *folderButton;
@property PicSkimGlassButton *pinButton;
@property PicSkimGlassButton *previous;
@property PicSkimGlassButton *next;
@property NSTextField *zoomLabel;
@property NSPanel *infoPanel;
@property BOOL zoomEmphasized;
@property BOOL pinned;
@end

@implementation PicSkimGlassChrome
@end

@interface PicSkimPointerTracker : NSObject {
@public
    std::function<void()> changed;
}
@property id monitor;
@end

@implementation PicSkimPointerTracker
- (void)dealloc {
    if (_monitor)
        [NSEvent removeMonitor:_monitor];
}

- (void)mouseEntered:(NSEvent *)event {
    Q_UNUSED(event);
    changed();
}
- (void)mouseExited:(NSEvent *)event {
    Q_UNUSED(event);
    changed();
}
@end

namespace {
char chromeKey;
char backdropKey;
char pointerTrackerKey;

NSView *nativeView(QWidget &widget) {
    if (QGuiApplication::platformName() != "cocoa" || !widget.windowHandle())
        return nil;
    return (__bridge NSView *)reinterpret_cast<void *>(widget.winId());
}

PicSkimGlass *glass(NSView *host, NSString *identifier, CGFloat radius, NSView *content, bool interactive = false) {
    auto *view = [[PicSkimGlass alloc] initWithFrame:NSZeroRect];
    view.identifier = identifier;
    view.cornerRadius = radius;
    view.contentView = content;
    view.effectIsInteractive = interactive;
    view.hidden = YES;
    [host addSubview:view positioned:NSWindowAbove relativeTo:nil];
    return view;
}

PicSkimGlassButton *button(QAction *action, NSString *symbol, NSString *label) {
    auto *control = [[PicSkimGlassButton alloc] initWithFrame:NSZeroRect];
    control->command = action;
    control.bordered = NO;
    control.target = control;
    control.action = @selector(runCommand:);
    [control setButtonType:NSButtonTypeMomentaryPushIn];
    control.image = symbol ? [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:label] : nil;
    control.accessibilityLabel = label;
    control.toolTip = label;
    return control;
}

void addGlyph(NSView *host, NSView *view, NSString *identifier, CGFloat opacity) {
    view.identifier = identifier;
    view.alphaValue = opacity;
    view.hidden = YES;
    view.wantsLayer = YES;
    auto *shadow = [[NSShadow alloc] init];
    shadow.shadowBlurRadius = 3;
    shadow.shadowOffset = NSMakeSize(0, -1);
    shadow.shadowColor = [NSColor colorWithName:nil dynamicProvider:^NSColor *(NSAppearance *appearance) {
        const bool dark = [[appearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]]
            isEqualToString:NSAppearanceNameDarkAqua];
        return [NSColor colorWithWhite:dark ? 0 : 1 alpha:0.85];
    }];
    view.shadow = shadow;
    [host addSubview:view positioned:NSWindowAbove relativeTo:nil];
}

void setGlyphSymbol(NSButton *control, NSString *symbol, NSString *label) {
    auto *config = [NSImageSymbolConfiguration configurationWithPointSize:17 weight:NSFontWeightSemibold];
    control.image = [[NSImage imageWithSystemSymbolName:symbol accessibilityDescription:label]
        imageWithSymbolConfiguration:config];
    control.contentTintColor = NSColor.labelColor;
    control.accessibilityLabel = label;
    control.toolTip = label;
}

PicSkimGlassButton *glyphButton(NSView *host, QAction *action, NSString *identifier, NSString *symbol, NSString *label) {
    auto *control = button(action, nil, label);
    setGlyphSymbol(control, symbol, label);
    addGlyph(host, control, identifier, 0.83);
    return control;
}

PicSkimGlassChrome *makeChrome(NSView *host, const MacWindowChrome::Commands &commands) {
    auto *chrome = [[PicSkimGlassChrome alloc] init];
    chrome.title = glass(host, @"picskim.glass.title", 13, [[NSView alloc] initWithFrame:NSZeroRect]);
    auto *statusContent = [[NSView alloc] initWithFrame:NSZeroRect];
    chrome.statusLabel = [NSTextField labelWithString:@""];
    chrome.statusLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;
    chrome.folderButton = button(commands.folder, @"folder", @"在 Finder 打开所在文件夹");
    chrome.folderButton.imagePosition = NSImageLeading;
    chrome.folderButton.cell.lineBreakMode = NSLineBreakByTruncatingMiddle;
    [statusContent addSubview:chrome.statusLabel];
    [statusContent addSubview:chrome.folderButton];
    chrome.status = glass(host, @"picskim.glass.status", 13, statusContent, true);

    chrome.pinButton = glyphButton(host, commands.pin, @"picskim.glyph.pin", @"pin", @"置顶");
    chrome.previous = glyphButton(host, commands.previous, @"picskim.glyph.previous", @"chevron.left", @"上一张");
    chrome.next = glyphButton(host, commands.next, @"picskim.glyph.next", @"chevron.right", @"下一张");

    chrome.zoomLabel = [PicSkimZoomLabel labelWithString:@""];
    chrome.zoomLabel.alignment = NSTextAlignmentCenter;
    chrome.zoomLabel.textColor = NSColor.labelColor;
    chrome.zoomLabel.font = [NSFont monospacedDigitSystemFontOfSize:16 weight:NSFontWeightSemibold];
    addGlyph(host, chrome.zoomLabel, @"picskim.glyph.zoom", 0.86);
    return chrome;
}

void position(NSView *host, NSView *view, const QRect &rect) {
    if (rect.isEmpty()) {
        if (!view.hidden)
            view.hidden = YES;
        return;
    }
    const CGFloat y = host.isFlipped ? rect.y() : NSHeight(host.bounds) - rect.y() - rect.height();
    const NSRect frame = NSMakeRect(rect.x(), y, rect.width(), rect.height());
    if (!NSEqualRects(view.frame, frame)) {
        view.frame = frame;
        if ([view isKindOfClass:PicSkimGlass.class])
            ((PicSkimGlass *)view).contentView.frame = view.bounds;
    }
    if (view.hidden)
        view.hidden = NO;
}

void updateNativeTitle(NSWindow *window, bool titleVisible, bool onTop) {
    const bool fullScreen = window.styleMask & NSWindowStyleMaskFullScreen;
    const auto level = onTop && !fullScreen ? NSFloatingWindowLevel : NSNormalWindowLevel;
    if (window.level != level)
        window.level = level;
    if (fullScreen)
        titleVisible = true;
    if (!(window.styleMask & NSWindowStyleMaskFullSizeContentView) && !fullScreen)
        window.styleMask |= NSWindowStyleMaskFullSizeContentView;
    if (!window.titlebarAppearsTransparent)
        window.titlebarAppearsTransparent = YES;
    const auto titleVisibility = titleVisible ? NSWindowTitleVisible : NSWindowTitleHidden;
    if (window.titleVisibility != titleVisibility)
        window.titleVisibility = titleVisibility;
    if (window.titlebarSeparatorStyle != NSTitlebarSeparatorStyleNone)
        window.titlebarSeparatorStyle = NSTitlebarSeparatorStyleNone;
    for (auto kind : {NSWindowCloseButton, NSWindowMiniaturizeButton, NSWindowZoomButton}) {
        NSButton *control = [window standardWindowButton:kind];
        if (control.hidden == titleVisible)
            control.hidden = !titleVisible;
    }
}
}

void MacWindowChrome::showBackdrop(QWidget &widget) {
    NSView *host = nativeView(widget);
    NSWindow *window = host.window;
    NSView *parent = host.superview;
    if (!window || !parent)
        return;
    PicSkimGlass *backdrop = objc_getAssociatedObject(host, &backdropKey);
    if (!backdrop) {
        backdrop = [[PicSkimGlass alloc] initWithFrame:host.frame];
        backdrop.identifier = @"picskim.glass.window";
        backdrop.cornerRadius = 0;
        backdrop.effectIsInteractive = NO;
        backdrop.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        objc_setAssociatedObject(host, &backdropKey, backdrop, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (backdrop.superview != parent) {
        backdrop.frame = host.frame;
        [parent addSubview:backdrop positioned:NSWindowBelow relativeTo:host];
    }
    window.opaque = NO;
    window.backgroundColor = NSColor.clearColor;
}

void MacWindowChrome::trackPointer(QWidget &widget, std::function<void()> changed) {
    NSView *host = nativeView(widget);
    host.window.acceptsMouseMovedEvents = YES;
    if (!host || objc_getAssociatedObject(host, &pointerTrackerKey))
        return;
    auto *tracker = [[PicSkimPointerTracker alloc] init];
    tracker->changed = std::move(changed);
    const NSTrackingAreaOptions options = NSTrackingMouseEnteredAndExited
        | NSTrackingActiveAlways | NSTrackingInVisibleRect | NSTrackingEnabledDuringMouseDrag;
    auto *area = [[NSTrackingArea alloc] initWithRect:NSZeroRect options:options owner:tracker userInfo:nil];
    [host addTrackingArea:area];
    __weak NSView *trackedView = host;
    __weak PicSkimPointerTracker *weakTracker = tracker;
    tracker.monitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskMouseMoved handler:^NSEvent *(NSEvent *event) {
        PicSkimPointerTracker *target = weakTracker;
        if (target && event.window && event.window == trackedView.window)
            target->changed();
        return event;
    }];
    objc_setAssociatedObject(host, &pointerTrackerKey, tracker, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

int MacWindowChrome::titleBarHeight(QWidget &widget) {
    constexpr int minimum = 30;
    NSWindow *window = nativeView(widget).window;
    return window ? qMax(minimum, qCeil(NSHeight(window.frame) - NSMaxY(window.contentLayoutRect))) : minimum;
}

void MacWindowChrome::update(QWidget &widget, const Overlays &overlays, const Commands &commands) {
    NSView *host = nativeView(widget);
    NSWindow *window = host.window;
    if (!window)
        return;
    PicSkimGlassChrome *chrome = objc_getAssociatedObject(host, &chromeKey);
    if (!chrome) {
        chrome = makeChrome(host, commands);
        objc_setAssociatedObject(host, &chromeKey, chrome, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    const bool pinned = commands.pin->isChecked();
    updateNativeTitle(window, !overlays.title.isEmpty(), pinned);

    position(host, chrome.title, overlays.title);
    position(host, chrome.status, overlays.status);
    position(host, chrome.pinButton, overlays.pin);
    position(host, chrome.previous, overlays.previous);
    position(host, chrome.next, overlays.next);
    QRect zoom = overlays.zoom;
    if (!zoom.isEmpty()) {
        NSString *text = overlays.zoomText.toNSString();
        if (![chrome.zoomLabel.stringValue isEqualToString:text])
            chrome.zoomLabel.stringValue = text;
        const bool emphasize = overlays.zoomEmphasized;
        if (chrome.zoomEmphasized != emphasize) {
            chrome.zoomEmphasized = emphasize;
            chrome.zoomLabel.font = [NSFont monospacedDigitSystemFontOfSize:emphasize ? 25 : 16 weight:NSFontWeightSemibold];
        }
        const int height = emphasize ? 33 : 24;
        zoom = QRect(zoom.x() + 2, zoom.y() + (zoom.height() - height) / 2, zoom.width() - 4, height);
    }
    position(host, chrome.zoomLabel, zoom);

    if (pinned != chrome.pinned) {
        chrome.pinned = pinned;
        if (!chrome.pinButton.hidden && !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
            auto *fade = [CATransition animation];
            fade.type = kCATransitionFade;
            fade.duration = 0.18;
            fade.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
            [chrome.pinButton.layer addAnimation:fade forKey:@"pinState"];
        }
        NSString *label = pinned ? @"取消置顶" : @"置顶";
        setGlyphSymbol(chrome.pinButton, pinned ? @"pin.fill" : @"pin", label);
    }
    chrome.previous.enabled = commands.previous->isEnabled();
    chrome.next.enabled = commands.next->isEnabled();

    if (!overlays.status.isEmpty()) {
        NSString *status = overlays.statusText.toNSString();
        if (![chrome.statusLabel.stringValue isEqualToString:status])
            chrome.statusLabel.stringValue = status;
        const CGFloat width = overlays.status.width();
        const CGFloat height = overlays.status.height();
        const bool hasFolder = !overlays.folderName.isEmpty();
        const CGFloat buttonWidth = hasFolder ? qMin<CGFloat>(width * .43, 285) : 0;
        chrome.statusLabel.frame = NSMakeRect(12, (height - 18) / 2, qMax<CGFloat>(0, width - buttonWidth - 24), 18);
        chrome.folderButton.hidden = !hasFolder;
        if (hasFolder) {
            chrome.folderButton.frame = NSMakeRect(width - buttonWidth - 8, 2, buttonWidth, height - 4);
            NSString *folderName = overlays.folderName.toNSString();
            if (![chrome.folderButton.title isEqualToString:folderName])
                chrome.folderButton.title = folderName;
            chrome.folderButton.toolTip = overlays.folderPath.toNSString();
        }
    }

    if (overlays.photo && window.visible && NSApp.active) {
        if (!chrome.infoPanel)
            chrome.infoPanel = MacImageCard::show(window, *overlays.photo);
    } else if (chrome.infoPanel) {
        hideInfo(widget);
    }
}

void MacWindowChrome::scrollInfo(QWidget &widget, int distance) {
    PicSkimGlassChrome *chrome = objc_getAssociatedObject(nativeView(widget), &chromeKey);
    if (chrome.infoPanel)
        MacImageCard::scroll(chrome.infoPanel, distance);
}

void MacWindowChrome::hideInfo(QWidget &widget) {
    PicSkimGlassChrome *chrome = objc_getAssociatedObject(nativeView(widget), &chromeKey);
    if (chrome.infoPanel) {
        MacImageCard::dismiss(chrome.infoPanel);
        chrome.infoPanel = nil;
    }
}
