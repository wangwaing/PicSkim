#import "Images.h"
#import "LegacyRaster.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <cmath>
#include <utility>

static const double pixelBudget = 256.0 * 1024 * 1024 / 4;

@implementation PSImage {
    CGImageSourceRef _gif;
}
- (void)dealloc { if (_gif) CFRelease(_gif); }
- (void)setGIFSource:(CGImageSourceRef)source { _gif = (CGImageSourceRef)CFRetain(source); }
- (NSUInteger)frameCount { return _gif ? CGImageSourceGetCount(_gif) : 1; }
- (NSUInteger)repeatCount {
    if (!_gif) return 1;
    NSDictionary *properties = CFBridgingRelease(CGImageSourceCopyProperties(_gif, nullptr));
    NSNumber *loop = properties[(__bridge NSString *)kCGImagePropertyGIFDictionary][(__bridge NSString *)kCGImagePropertyGIFLoopCount];
    return !loop ? 1 : loop.unsignedIntegerValue ? loop.unsignedIntegerValue + 1 : NSUIntegerMax;
}
- (NSImage *)frameAtIndex:(NSUInteger)index {
    if (!_gif) return self.image;
    CGImageRef pixels = CGImageSourceCreateImageAtIndex(_gif, index, (__bridge CFDictionaryRef)@{
        (__bridge NSString *)kCGImageSourceShouldCacheImmediately:@YES
    });
    if (!pixels) return nil;
    NSImage *frame = [[NSImage alloc] initWithCGImage:pixels size:NSZeroSize];
    CGImageRelease(pixels);
    return frame;
}
- (NSTimeInterval)delayAtIndex:(NSUInteger)index {
    if (!_gif) return 0.1;
    NSDictionary *properties = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(_gif, index, nullptr));
    NSDictionary *gif = properties[(__bridge NSString *)kCGImagePropertyGIFDictionary];
    NSNumber *value = gif[(__bridge NSString *)kCGImagePropertyGIFUnclampedDelayTime] ?: gif[(__bridge NSString *)kCGImagePropertyGIFDelayTime];
    const double delay = value.doubleValue;
    return delay >= 0.02 && std::isfinite(delay) ? delay : 0.1;
}
@end

static BOOL PSImageExtension(NSString *extension) {
    static NSSet<NSString *> *extensions;
    static NSArray<NSString *> *types;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        extensions = [NSSet setWithArray:@[@"jpg",@"jpeg",@"jpe",@"png",@"gif",@"bmp",@"tif",@"tiff",
            @"webp",@"heic",@"heif",@"avif",@"ico",@"svg",@"icns",@"jp2",@"j2k",@"tga",
            @"pbm",@"pgm",@"ppm",@"pnm",@"wbmp",@"xbm",@"xpm"]];
        types = CFBridgingRelease(CGImageSourceCopyTypeIdentifiers());
    });
    NSString *suffix = extension.lowercaseString;
    if ([extensions containsObject:suffix]) return YES;
    UTType *type = [UTType typeWithFilenameExtension:suffix];
    return type && [type conformsToType:UTTypeImage] && [types containsObject:type.identifier];
}

BOOL PSCanOpen(NSURL *url) {
    if (!url.isFileURL || ![NSFileManager.defaultManager isReadableFileAtPath:url.path]) return NO;
    NSNumber *directory = nil, *regular = nil;
    [url getResourceValue:&directory forKey:NSURLIsDirectoryKey error:nil];
    [url getResourceValue:&regular forKey:NSURLIsRegularFileKey error:nil];
    return directory.boolValue || (regular.boolValue && PSImageExtension(url.pathExtension));
}

NSArray<NSURL *> *PSImagesInFolder(NSURL *folder, NSURL *selected, NSOperation *operation) {
    NSMutableArray<NSURL *> *images = [NSMutableArray array];
    NSArray *keys = @[NSURLIsRegularFileKey, NSURLIsReadableKey];
    NSArray *urls = [NSFileManager.defaultManager contentsOfDirectoryAtURL:folder includingPropertiesForKeys:keys
                                options:NSDirectoryEnumerationSkipsHiddenFiles error:nil];
    BOOL foundSelection = NO;
    NSString *selectedPath = selected.URLByStandardizingPath.path;
    for (NSURL *url in urls) {
        if (operation.cancelled) return @[];
        if (!PSImageExtension(url.pathExtension)) continue;
        NSDictionary *attributes = [url resourceValuesForKeys:keys error:nil];
        if (![attributes[NSURLIsRegularFileKey] boolValue] || ![attributes[NSURLIsReadableKey] boolValue]) continue;
        NSURL *standard = url.URLByStandardizingPath;
        if (selectedPath && [standard.path isEqualToString:selectedPath]) {
            [images addObject:selected];
            foundSelection = YES;
        } else
            [images addObject:standard];
    }
    if (selected && !foundSelection) [images addObject:selected];
    NSLocale *locale = [[NSLocale alloc] initWithLocaleIdentifier:@"zh_CN"];
    [images sortUsingComparator:^NSComparisonResult(NSURL *left, NSURL *right) {
        NSComparisonResult order = [left.lastPathComponent compare:right.lastPathComponent
            options:NSNumericSearch | NSCaseInsensitiveSearch range:NSMakeRange(0,left.lastPathComponent.length)
            locale:locale];
        return order == NSOrderedSame ? [left.path compare:right.path options:NSLiteralSearch] : order;
    }];
    return images;
}

NSDictionary *PSImageProperties(NSURL *url) {
    CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)url, nullptr);
    if (!source) return @{};
    NSDictionary *properties = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source, CGImageSourceGetPrimaryImageIndex(source), nullptr));
    CFRelease(source);
    return properties ?: @{};
}

static CGImageRef PSResize(CGImageRef image, size_t w, size_t h) {
    CGColorSpaceRef source = CGImageGetColorSpace(image);
    CGColorSpaceRef color = source && CGColorSpaceGetModel(source)==kCGColorSpaceModelRGB
        ? CGColorSpaceRetain(source) : CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context = CGBitmapContextCreate(nullptr,w,h,8,0,color,kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(color);
    if (!context) return nullptr;
    CGContextSetInterpolationQuality(context,kCGInterpolationHigh);
    CGContextDrawImage(context,CGRectMake(0,0,w,h),image);
    CGImageRef result = CGBitmapContextCreateImage(context);
    CGContextRelease(context);
    return result;
}

PSImage *PSReadImage(NSURL *url, NSUInteger maxSide) {
    CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)url, nullptr);
    const NSUInteger primary = source ? CGImageSourceGetPrimaryImageIndex(source) : 0;
    NSDictionary *properties = source ? CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source, primary, nullptr)) : nil;
    double width = [properties[(__bridge NSString *)kCGImagePropertyPixelWidth] doubleValue];
    double height = [properties[(__bridge NSString *)kCGImagePropertyPixelHeight] doubleValue];
    if (width > 0 && height > 0) {
        const NSInteger orientation = [properties[(__bridge NSString *)kCGImagePropertyOrientation] integerValue];
        const BOOL orient = orientation > 1 && orientation <= 8;
        const BOOL sized = maxSide && fmax(width,height) > double(maxSide);
        if ((!sized && width*height > pixelBudget) || !std::isfinite(width*height)) {
            CFRelease(source);
            return nil;
        }
        NSMutableDictionary *options = [@{(__bridge NSString *)kCGImageSourceShouldCacheImmediately:@YES} mutableCopy];
        CGImageRef pixels = nullptr;
        if (sized || orient) {
            options[(__bridge NSString *)kCGImageSourceCreateThumbnailFromImageAlways] = @YES;
            options[(__bridge NSString *)kCGImageSourceCreateThumbnailWithTransform] = @YES;
            options[(__bridge NSString *)kCGImageSourceThumbnailMaxPixelSize] = @(sized ? double(maxSide) : fmax(width,height));
            pixels = CGImageSourceCreateThumbnailAtIndex(source, primary, (__bridge CFDictionaryRef)options);
        }
        if (!pixels && !orient && width*height <= pixelBudget)
            pixels = CGImageSourceCreateImageAtIndex(source, primary, (__bridge CFDictionaryRef)options);
        if (pixels && sized) {
            if (orientation>=5 && orientation<=8) std::swap(width,height);
            const double ratio = double(maxSide)/fmax(width,height);
            const size_t w = fmax(1, round(width*ratio)), h = fmax(1, round(height*ratio));
            if (CGImageGetWidth(pixels)!=w || CGImageGetHeight(pixels)!=h) {
                CGImageRef resized = PSResize(pixels,w,h);
                CGImageRelease(pixels);
                pixels = resized;
            }
        }
        if (pixels) {
            PSImage *decoded = [PSImage new];
            decoded.image = [[NSImage alloc] initWithCGImage:pixels size:NSZeroSize];
            if (!maxSide && CFEqual(CGImageSourceGetType(source), CFSTR("com.compuserve.gif")) && CGImageSourceGetCount(source) > 1)
                [decoded setGIFSource:source];
            CGImageRelease(pixels);
            CFRelease(source);
            return decoded;
        }
    }
    if (source) CFRelease(source);
    if (![url.pathExtension.lowercaseString isEqualToString:@"svg"]) {
        CGImageRef pixels = PSCreateLegacyRaster(url,(size_t)pixelBudget);
        if (!pixels) return nil;
        const size_t width = CGImageGetWidth(pixels), height = CGImageGetHeight(pixels);
        if (maxSide && fmax(width,height)>maxSide) {
            const double ratio = double(maxSide)/fmax(width,height);
            CGImageRef preview = PSResize(pixels,fmax(1,round(width*ratio)),fmax(1,round(height*ratio)));
            CGImageRelease(pixels);
            if (!preview) return nil;
            pixels = preview;
        }
        PSImage *decoded = [PSImage new];
        decoded.image = [[NSImage alloc] initWithCGImage:pixels size:NSZeroSize];
        CGImageRelease(pixels);
        return decoded;
    }
    NSImage *vector = [[NSImage alloc] initWithContentsOfURL:url];
    const NSSize original = vector.size;
    if (!vector.valid || original.width <= 0 || original.height <= 0 ||
        !std::isfinite(original.width * original.height)) return nil;
    const double longest = fmax(original.width,original.height);
    const double ratio = maxSide ? fmin(1, double(maxSide)/longest) : 1;
    const NSSize output = NSMakeSize(fmax(1, round(original.width*ratio)), fmax(1, round(original.height*ratio)));
    if (output.width*output.height > pixelBudget) return nil;
    PSImage *decoded = [PSImage new];
    decoded.image = [NSImage imageWithSize:output flipped:NO drawingHandler:^BOOL(NSRect frame) {
        [vector drawInRect:frame];
        return YES;
    }];
    return decoded;
}
