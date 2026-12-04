#include "macwindowchrome.h"
#include "macimagecard.h"

#import <AppKit/AppKit.h>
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

@interface PicSkimGlassChrome : NSObject
@property PicSkimGlass *title;
@property PicSkimGlass *status;
@property PicSkimGlass *pin;
@property PicSkimGlass *previous;
@property PicSkimGlass *next;
@property PicSkimGlass *zoom;
@property NSTextField *statusLabel;
@property PicSkimGlassButton *folderButton;
@property PicSkimGlassButton *pinButton;
@property NSTextField *zoomLabel;
@property NSPanel *infoPanel;
@property BOOL zoomEmphasized;
@property BOOL pinned;
@end

@implementation PicSkimGlassChrome
@end

namespace {
char chromeKey;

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

    chrome.pinButton = button(commands.pin, @"pin", @"置顶");
    chrome.pin = glass(host, @"picskim.glass.pin", 17, chrome.pinButton, true);
    chrome.previous = glass(host, @"picskim.glass.previous", 18, button(commands.previous, @"chevron.left", @"上一张"), true);
    chrome.next = glass(host, @"picskim.glass.next", 18, button(commands.next, @"chevron.right", @"下一张"), true);

    auto *zoomContent = [[NSView alloc] initWithFrame:NSZeroRect];
    chrome.zoomLabel = [NSTextField labelWithString:@""];
    chrome.zoomLabel.alignment = NSTextAlignmentCenter;
    chrome.zoomLabel.font = [NSFont monospacedDigitSystemFontOfSize:16 weight:NSFontWeightSemibold];
    [zoomContent addSubview:chrome.zoomLabel];
    chrome.zoom = glass(host, @"picskim.glass.zoom", 20, zoomContent);
    return chrome;
}

void position(NSView *host, PicSkimGlass *glassView, const QRect &rect) {
    if (rect.isEmpty()) {
        if (!glassView.hidden)
            glassView.hidden = YES;
        return;
    }
    const CGFloat y = host.isFlipped ? rect.y() : NSHeight(host.bounds) - rect.y() - rect.height();
    const NSRect frame = NSMakeRect(rect.x(), y, rect.width(), rect.height());
    if (!NSEqualRects(glassView.frame, frame)) {
        glassView.frame = frame;
        glassView.contentView.frame = glassView.bounds;
    }
    if (glassView.hidden)
        glassView.hidden = NO;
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
    position(host, chrome.pin, overlays.pin);
    position(host, chrome.previous, overlays.previous);
    position(host, chrome.next, overlays.next);
    position(host, chrome.zoom, overlays.zoom);
    if (!overlays.zoom.isEmpty()) {
        NSString *text = overlays.zoomText.toNSString();
        if (![chrome.zoomLabel.stringValue isEqualToString:text])
            chrome.zoomLabel.stringValue = text;
        const bool emphasize = overlays.zoomEmphasized;
        if (chrome.zoomEmphasized != emphasize) {
            chrome.zoomEmphasized = emphasize;
            chrome.zoomLabel.font = [NSFont monospacedDigitSystemFontOfSize:emphasize ? 25 : 16 weight:NSFontWeightSemibold];
        }
        const CGFloat height = emphasize ? 33 : 24;
        chrome.zoomLabel.frame = NSMakeRect(2, (overlays.zoom.height() - height) / 2, overlays.zoom.width() - 4, height);
    }

    if (pinned != chrome.pinned) {
        chrome.pinned = pinned;
        NSString *label = pinned ? @"取消置顶" : @"置顶";
        chrome.pinButton.image = [NSImage imageWithSystemSymbolName:pinned ? @"pin.fill" : @"pin" accessibilityDescription:label];
        chrome.pinButton.accessibilityLabel = label;
        chrome.pinButton.toolTip = label;
    }
    static_cast<NSButton *>(chrome.previous.contentView).enabled = commands.previous->isEnabled();
    static_cast<NSButton *>(chrome.next.contentView).enabled = commands.next->isEnabled();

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
