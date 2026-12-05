#import "Images.h"

#import <MapKit/MapKit.h>
#include <cmath>
#include <algorithm>

@interface PicSkimCardContent : NSView
@end

@implementation PicSkimCardContent
- (BOOL)isFlipped { return YES; }
@end

namespace {
constexpr CGFloat margin = 16;
constexpr CGFloat rowHeight = 22;
constexpr CGFloat mapFooterHeight = 171;

NSTextField *label(NSView *parent, NSString *text, NSRect frame, NSFont *font, NSColor *color) {
    auto *field = [NSTextField labelWithString:text];
    field.frame = frame;
    field.font = font;
    field.textColor = color;
    field.lineBreakMode = NSLineBreakByTruncatingMiddle;
    [parent addSubview:field];
    return field;
}

CGFloat addRows(NSView *content, CGFloat y, CGFloat width, NSString *title,
                NSArray<NSArray<NSString *> *> *rows) {
    const CGFloat inner = width - 2 * margin;
    label(content, title, NSMakeRect(margin, y, inner, 19),
          [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold], NSColor.labelColor);
    y += 22;
    for (NSArray<NSString *> *row in rows) {
        NSString *key = row[0], *value = row[1];
        label(content, key, NSMakeRect(margin, y, 84, 18),
              [NSFont systemFontOfSize:12], NSColor.secondaryLabelColor);
        auto *field = label(content, value, NSMakeRect(margin + 90, y, inner - 90, 18),
                            [NSFont systemFontOfSize:12], NSColor.labelColor);
        field.toolTip = value;
        y += rowHeight;
    }
    return y + 10;
}

void addMap(NSView *content, CGFloat y, CGFloat width, CLLocationCoordinate2D coordinate) {
    const CGFloat inner = width - 2 * margin;
    NSString *coordinates = [NSString stringWithFormat:@"拍摄位置  %.5f°, %.5f°", coordinate.latitude, coordinate.longitude];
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

NSScrollView *cardScroll(NSURL *url, NSImage *image, NSArray *file, NSArray *capture, NSString *properties, CGFloat width, CGFloat heightLimit) {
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
    thumbnail.image = image;
    thumbnail.imageScaling = NSImageScaleProportionallyUpOrDown;
    [content addSubview:thumbnail];
    const CGFloat nameX = margin + 70;
    label(content, url.lastPathComponent, NSMakeRect(nameX, 20, width - nameX - margin, 23),
          [NSFont systemFontOfSize:17 weight:NSFontWeightSemibold], NSColor.labelColor);
    NSString *folder = url.URLByDeletingLastPathComponent.path;
    NSString *path = [folder stringByReplacingOccurrencesOfString:@"/" withString:@" › "];
    auto *pathLabel = label(content, path, NSMakeRect(nameX, 46, width - nameX - margin, 19),
                            [NSFont systemFontOfSize:11], NSColor.secondaryLabelColor);
    pathLabel.toolTip = folder;
    CGFloat y = addRows(content, 83, width, @"文件信息", file);
    if (capture.count) y = addRows(content, y, width, @"拍摄参数", capture);
    if (properties.length) {
        label(content, @"详细元数据", NSMakeRect(margin, y, width - 2 * margin, 19),
              [NSFont systemFontOfSize:12 weight:NSFontWeightSemibold], NSColor.labelColor);
        y += 22;
        auto *details = [NSTextField wrappingLabelWithString:properties];
        details.font = [NSFont monospacedSystemFontOfSize:11 weight:NSFontWeightRegular];
        details.textColor = NSColor.secondaryLabelColor;
        const CGFloat inner = width - 2 * margin;
        const CGFloat detailHeight = std::ceil([details.cell cellSizeForBounds:NSMakeRect(0, 0, inner, CGFLOAT_MAX)].height);
        details.frame = NSMakeRect(margin, y, inner, detailHeight);
        [content addSubview:details];
        y += detailHeight;
    }

    content.frame = NSMakeRect(0, 0, width, y + 12);
    scroll.frame = NSMakeRect(0, 0, width, std::min(heightLimit, y + 12));
    return scroll;
}
}

NSPanel *PSShowPhotoCard(NSWindow *parent, NSURL *url, NSImage *image, NSSize imageSize, NSDictionary *properties) {
    NSMutableArray *file = [NSMutableArray array];
    NSMutableArray *capture = [NSMutableArray array];
    NSDictionary *metadata = [url resourceValuesForKeys:@[NSURLFileSizeKey, NSURLCreationDateKey] error:nil];
    NSNumber *size = metadata[NSURLFileSizeKey];
    if (size) [file addObject:@[@"文件大小", [NSByteCountFormatter stringFromByteCount:size.longLongValue countStyle:NSByteCountFormatterCountStyleFile]]];
    NSDate *created = metadata[NSURLCreationDateKey];
    if (created) [file addObject:@[@"创建日期", [NSDateFormatter localizedStringFromDate:created dateStyle:NSDateFormatterShortStyle timeStyle:NSDateFormatterShortStyle]]];
    [file addObject:@[@"像素尺寸", [NSString stringWithFormat:@"%.0f × %.0f",imageSize.width,imageSize.height]]];
    NSString *profile = properties[(__bridge NSString *)kCGImagePropertyProfileName];
    if (profile.length) [file addObject:@[@"色彩配置", profile]];
    NSDictionary *exif = properties[(__bridge NSString *)kCGImagePropertyExifDictionary];
    NSDictionary *tiff = properties[(__bridge NSString *)kCGImagePropertyTIFFDictionary];
    void (^add)(NSString *, id) = ^(NSString *key, id value) {
        if ([value isKindOfClass:NSArray.class]) value = [value firstObject];
        if (value) [capture addObject:@[key, [value description]]];
    };
    add(@"拍摄时间", exif[(__bridge NSString *)kCGImagePropertyExifDateTimeOriginal]);
    add(@"相机型号", tiff[(__bridge NSString *)kCGImagePropertyTIFFModel] ?: tiff[(__bridge NSString *)kCGImagePropertyTIFFMake]);
    add(@"镜头", exif[(__bridge NSString *)kCGImagePropertyExifLensModel]);
    NSNumber *aperture = exif[(__bridge NSString *)kCGImagePropertyExifFNumber];
    if (aperture) add(@"光圈", [NSString stringWithFormat:@"ƒ/%g",aperture.doubleValue]);
    NSNumber *focal = exif[(__bridge NSString *)kCGImagePropertyExifFocalLength];
    if (focal) add(@"焦距", [NSString stringWithFormat:@"%g mm",focal.doubleValue]);
    NSNumber *exposure = exif[(__bridge NSString *)kCGImagePropertyExifExposureTime];
    if (exposure) {
        const double seconds = exposure.doubleValue;
        const double denominator = seconds>0 ? 1/seconds : 0;
        if (seconds<1 && denominator>0 && fabs(denominator-round(denominator))<.025)
            add(@"快门", [NSString stringWithFormat:@"1/%.0f 秒",denominator]);
        else add(@"快门", [NSString stringWithFormat:@"%g 秒",seconds]);
    }
    add(@"ISO", exif[(__bridge NSString *)kCGImagePropertyExifISOSpeedRatings] ?: exif[(__bridge NSString *)kCGImagePropertyExifISOSpeed]);
    NSNumber *balance = exif[(__bridge NSString *)kCGImagePropertyExifWhiteBalance];
    if (balance) add(@"白平衡", balance.boolValue ? @"手动" : @"自动");
    NSDictionary *gps = properties[(__bridge NSString *)kCGImagePropertyGPSDictionary];
    NSNumber *lat = gps[(__bridge NSString *)kCGImagePropertyGPSLatitude], *lon = gps[(__bridge NSString *)kCGImagePropertyGPSLongitude];
    CLLocationCoordinate2D coordinate = kCLLocationCoordinate2DInvalid;
    if (lat && lon) {
        coordinate = CLLocationCoordinate2DMake(lat.doubleValue,lon.doubleValue);
        if ([gps[(__bridge NSString *)kCGImagePropertyGPSLatitudeRef] isEqual:@"S"]) coordinate.latitude = -fabs(coordinate.latitude);
        if ([gps[(__bridge NSString *)kCGImagePropertyGPSLongitudeRef] isEqual:@"W"]) coordinate.longitude = -fabs(coordinate.longitude);
    }
    NSMutableString *details = [NSMutableString string];
    for (NSString *key in [[properties allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
        id value = properties[key];
        if ([value isKindOfClass:NSData.class]) value = [NSString stringWithFormat:@"二进制数据（%lu 字节）",(unsigned long)[value length]];
        NSString *description = [value description];
        if (description.length>1200) description = [[description substringToIndex:1200] stringByAppendingString:@"…"];
        [details appendFormat:@"%@: %@\n", key, description];
        if (details.length > 16000) break;
    }
    NSScreen *screen = parent.screen;
    if (!screen)
        screen = NSScreen.mainScreen;
    if (!screen)
        return nil;
    const NSRect available = NSInsetRect(screen.visibleFrame, 10, 10);
    const CGFloat width = std::min<CGFloat>(436, NSWidth(available));
    const CGFloat height = std::min<CGFloat>(580, NSHeight(available));
    const CGFloat footerHeight = CLLocationCoordinate2DIsValid(coordinate) ? mapFooterHeight : 0;
    auto *scroll = cardScroll(url, image, file, capture, details, width, height - footerHeight);
    const CGFloat contentHeight = NSHeight(scroll.frame) + footerHeight;
    const CGFloat left = std::clamp(NSMidX(parent.frame) - width / 2, NSMinX(available), NSMaxX(available) - width);
    const CGFloat bottom = std::clamp(NSMidY(parent.frame) - contentHeight / 2, NSMinY(available), NSMaxY(available) - contentHeight);
    auto *panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(left, bottom, width, contentHeight)
                                             styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                                               backing:NSBackingStoreBuffered defer:NO];
    panel.releasedWhenClosed = NO;
    panel.opaque = NO;
    panel.backgroundColor = NSColor.clearColor;
    panel.hasShadow = YES;
    panel.ignoresMouseEvents = YES;
    panel.accessibilityLabel = @"图片信息";

    auto *glass = [[NSGlassEffectView alloc] initWithFrame:NSMakeRect(0, 0, width, contentHeight)];
    glass.identifier = @"picskim.glass.photo-card";
    glass.cornerRadius = 23;
    auto *layout = [[PicSkimCardContent alloc] initWithFrame:glass.bounds];
    [layout addSubview:scroll];
    if (footerHeight)
        addMap(layout, NSHeight(scroll.frame), width, coordinate);
    glass.contentView = layout;
    panel.contentView = glass;
    [parent addChildWindow:panel ordered:NSWindowAbove];
    [panel orderFront:nil];
    return panel;
}

void PSScrollPhotoCard(NSPanel *panel, CGFloat distance) {
    auto *glass = (NSGlassEffectView *)panel.contentView;
    auto *scroll = (NSScrollView *)glass.contentView.subviews.firstObject;
    NSClipView *clip = scroll.contentView;
    NSRect bounds = clip.bounds;
    bounds.origin.y -= distance;
    [clip scrollToPoint:[clip constrainBoundsRect:bounds].origin];
    [scroll reflectScrolledClipView:clip];
}
