#include "macwindowchrome.h"

#import <AppKit/AppKit.h>
#include <QGuiApplication>
#include <QWidget>
#include <QtMath>

namespace {
NSWindow *nativeWindow(QWidget &widget) {
    if (QGuiApplication::platformName() != "cocoa" || !widget.windowHandle())
        return nil;
    auto *view = (__bridge NSView *)reinterpret_cast<void *>(widget.winId());
    return view.window;
}
}

int MacWindowChrome::titleBarHeight(QWidget &widget) {
    constexpr int minimum = 30;
    NSWindow *window = nativeWindow(widget);
    if (!window)
        return minimum;
    return qMax(minimum, qCeil(NSHeight(window.frame) - NSMaxY(window.contentLayoutRect)));
}

void MacWindowChrome::update(QWidget &widget, bool titleVisible, bool onTop) {
    NSWindow *window = nativeWindow(widget);
    if (!window)
        return;
    const bool fullScreen = window.styleMask & NSWindowStyleMaskFullScreen;
    const auto level = onTop && !fullScreen ? NSFloatingWindowLevel : NSNormalWindowLevel;
    if (window.level != level)
        window.level = level;
    if (fullScreen) {
        // AppKit reveals its own title bar at the edge of a native full-screen Space.
        titleVisible = true;
    } else {
        if (!(window.styleMask & NSWindowStyleMaskFullSizeContentView))
            window.styleMask |= NSWindowStyleMaskFullSizeContentView;
        if (window.titlebarAppearsTransparent == titleVisible)
            window.titlebarAppearsTransparent = !titleVisible;
    }
    const auto titleVisibility = titleVisible ? NSWindowTitleVisible : NSWindowTitleHidden;
    if (window.titleVisibility != titleVisibility)
        window.titleVisibility = titleVisibility;
    const auto separator = titleVisible ? NSTitlebarSeparatorStyleAutomatic : NSTitlebarSeparatorStyleNone;
    if (window.titlebarSeparatorStyle != separator)
        window.titlebarSeparatorStyle = separator;
    for (auto kind : {NSWindowCloseButton, NSWindowMiniaturizeButton, NSWindowZoomButton}) {
        NSButton *button = [window standardWindowButton:kind];
        if (button.hidden == titleVisible)
            button.hidden = !titleVisible;
    }
}
