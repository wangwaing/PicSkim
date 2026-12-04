#include "macimagecard.h"
#include "macwindowchrome.h"

#import <MapKit/MapKit.h>
#include <cmath>

@interface PicSkimCardContent : NSView
@end

@implementation PicSkimCardContent
- (BOOL)isFlipped { return YES; }
@end

namespace {
constexpr CGFloat margin = 16;
constexpr CGFloat rowHeight = 22;
constexpr CGFloat mapFooterHeight = 171;

NSTextField *label(NSView *parent, const QString &text, NSRect frame, NSFont *font, NSColor *color) {
    auto *field = [NSTextField labelWithString:text.toNSString()];
    field.frame = frame;
    field.font = font;
    field.textColor = color;
    field.lineBreakMode = NSLineBreakByTruncatingMiddle;
    [parent addSubview:field];
    return field;
}

CGFloat addRows(NSView *content, CGFloat y, CGFloat width, const QString &title,
                const QList<QPair<QString, QString>> &rows) {
    const CGFloat inner = width - 2 * margin;
    label(content, title, NSMakeRect(margin, y, inner, 19),
          [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold], NSColor.labelColor);
    y += 22;
    for (const auto &[key, value] : rows) {
        label(content, key, NSMakeRect(margin, y, 84, 18),
              [NSFont systemFontOfSize:12], NSColor.secondaryLabelColor);
        auto *field = label(content, value, NSMakeRect(margin + 90, y, inner - 90, 18),
                            [NSFont systemFontOfSize:12], NSColor.labelColor);
        field.toolTip = value.toNSString();
        y += rowHeight;
    }
    return y + 10;
}

void addMap(NSView *content, CGFloat y, CGFloat width, const QPointF &gps) {
    const CLLocationCoordinate2D coordinate{gps.y(), gps.x()};
    const CGFloat inner = width - 2 * margin;
    const QString coordinates = QString("拍摄位置  %1°, %2°").arg(gps.y(), 0, 'f', 5).arg(gps.x(), 0, 'f', 5);
    label(content, coordinates, NSMakeRect(margin, y, inner, 19),
          [NSFont systemFontOfSize:12 weight:NSFontWeightSemibold], NSColor.labelColor);
    auto *map = [[MKMapView alloc] initWithFrame:NSMakeRect(margin, y + 23, inner, 132)];
    map.identifier = @"picskim.photo.map";
    map.preferredConfiguration = [[MKStandardMapConfiguration alloc] initWithElevationStyle:MKMapElevationStyleFlat
                                                                                   emphasisStyle:MKStandardMapEmphasisStyleMuted];
    map.zoomEnabled = NO;
    map.scrollEnabled = NO;
    map.pitchEnabled = NO;
    map.rotateEnabled = NO;
    map.showsUserLocation = NO;
    map.showsCompass = NO;
    [content addSubview:map];
    auto *marker = [[MKPointAnnotation alloc] init];
    marker.coordinate = coordinate;
    marker.title = @"拍摄位置";
    [map addAnnotation:marker];
    [map setRegion:MKCoordinateRegionMakeWithDistance(coordinate, 2000, 2000) animated:NO];
}

NSScrollView *cardScroll(const MacWindowChrome::PhotoCard &photo, CGFloat width, CGFloat heightLimit) {
    auto *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, width, heightLimit)];
    scroll.identifier = @"picskim.photo.scroll";
    scroll.drawsBackground = NO;
    scroll.hasVerticalScroller = YES;
    scroll.autohidesScrollers = YES;
    scroll.scrollerStyle = NSScrollerStyleOverlay;
    auto *content = [[PicSkimCardContent alloc] initWithFrame:NSMakeRect(0, 0, width, heightLimit)];
    scroll.documentView = content;

    auto *thumbnail = [[NSImageView alloc] initWithFrame:NSMakeRect(margin, 15, 58, 58)];
    thumbnail.identifier = @"picskim.photo.thumbnail";
    if (CGImageRef pixels = photo.thumbnail.toCGImage()) {
        thumbnail.image = [[NSImage alloc] initWithCGImage:pixels size:NSZeroSize];
        CGImageRelease(pixels);
    }
    thumbnail.imageScaling = NSImageScaleProportionallyUpOrDown;
    [content addSubview:thumbnail];
    const CGFloat nameX = margin + 70;
    label(content, photo.filename, NSMakeRect(nameX, 20, width - nameX - margin, 23),
          [NSFont systemFontOfSize:17 weight:NSFontWeightSemibold], NSColor.labelColor);
    QString path = photo.folderPath;
    if (path.startsWith('/') && path.size() > 1) {
        path.remove(0, 1);
        path.replace("/", " › ");
    }
    auto *pathLabel = label(content, path.trimmed(), NSMakeRect(nameX, 46, width - nameX - margin, 19),
                            [NSFont systemFontOfSize:11], NSColor.secondaryLabelColor);
    pathLabel.toolTip = photo.folderPath.toNSString();

    CGFloat y = addRows(content, 83, width, "文件信息", photo.file);
    if (!photo.metadata.capture.isEmpty())
        y = addRows(content, y, width, "拍摄参数", photo.metadata.capture);
    if (!photo.metadata.details.isEmpty()) {
        label(content, "详细元数据", NSMakeRect(margin, y, width - 2 * margin, 19),
              [NSFont systemFontOfSize:12 weight:NSFontWeightSemibold], NSColor.labelColor);
        y += 22;
        auto *details = [NSTextField wrappingLabelWithString:photo.metadata.details.toNSString()];
        details.font = [NSFont monospacedSystemFontOfSize:11 weight:NSFontWeightRegular];
        details.textColor = NSColor.secondaryLabelColor;
        const CGFloat inner = width - 2 * margin;
        const CGFloat detailHeight = std::ceil([details.cell cellSizeForBounds:NSMakeRect(0, 0, inner, CGFLOAT_MAX)].height);
        details.frame = NSMakeRect(margin, y, inner, detailHeight);
        [content addSubview:details];
        y += detailHeight;
    }

    content.frame = NSMakeRect(0, 0, width, y + 12);
    scroll.frame = NSMakeRect(0, 0, width, qMin(heightLimit, y + 12));
    return scroll;
}
}

NSPanel *MacImageCard::show(NSWindow *parent, const MacWindowChrome::PhotoCard &photo) {
    NSScreen *screen = parent.screen;
    if (!screen)
        screen = NSScreen.mainScreen;
    if (!screen)
        return nil;
    const NSRect available = NSInsetRect(screen.visibleFrame, 10, 10);
    const CGFloat width = qMin<CGFloat>(436, NSWidth(available));
    const CGFloat height = qMin<CGFloat>(580, NSHeight(available));
    const CGFloat footerHeight = photo.metadata.coordinates ? mapFooterHeight : 0;
    auto *scroll = cardScroll(photo, width, height - footerHeight);
    const CGFloat contentHeight = NSHeight(scroll.frame) + footerHeight;
    const CGFloat left = qBound(NSMinX(available), NSMidX(parent.frame) - width / 2, NSMaxX(available) - width);
    const CGFloat bottom = qBound(NSMinY(available), NSMidY(parent.frame) - contentHeight / 2, NSMaxY(available) - contentHeight);
    auto *panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(left, bottom, width, contentHeight)
                                             styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                                               backing:NSBackingStoreBuffered defer:NO];
    panel.releasedWhenClosed = NO;
    panel.opaque = NO;
    panel.releasedWhenClosed = NO;
    panel.backgroundColor = NSColor.clearColor;
    panel.hasShadow = YES;
    panel.ignoresMouseEvents = YES;
    panel.accessibilityLabel = @"图片信息";

    auto *glass = [[NSGlassEffectView alloc] initWithFrame:NSMakeRect(0, 0, width, contentHeight)];
    glass.identifier = @"picskim.glass.photo-card";
    glass.cornerRadius = 23;
    auto *layout = [[PicSkimCardContent alloc] initWithFrame:glass.bounds];
    [layout addSubview:scroll];
    if (photo.metadata.coordinates)
        addMap(layout, NSHeight(scroll.frame), width, *photo.metadata.coordinates);
    glass.contentView = layout;
    panel.contentView = glass;
    [parent addChildWindow:panel ordered:NSWindowAbove];
    [panel orderFront:nil];
    return panel;
}

void MacImageCard::dismiss(NSPanel *panel) {
    [panel.parentWindow removeChildWindow:panel];
    [panel orderOut:nil];
    [panel close];
}

void MacImageCard::scroll(NSPanel *panel, int distance) {
    auto *glass = (NSGlassEffectView *)panel.contentView;
    auto *scroll = (NSScrollView *)glass.contentView.subviews.firstObject;
    NSClipView *clip = scroll.contentView;
    NSRect bounds = clip.bounds;
    bounds.origin.y -= distance;
    [clip scrollToPoint:[clip constrainBoundsRect:bounds].origin];
    [scroll reflectScrolledClipView:clip];
}
