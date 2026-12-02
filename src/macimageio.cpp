#include "macimageio.h"

#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CoreGraphics.h>
#include <ImageIO/ImageIO.h>
#include <QColorSpace>
#include <QImageReader>
#include <QUrl>
#include <limits>
#include <memory>
#include <type_traits>

namespace {
struct CfRelease {
    void operator()(CFTypeRef value) const { CFRelease(value); }
};

template <class Ref>
using ScopedCF = std::unique_ptr<std::remove_pointer_t<Ref>, CfRelease>;

QSize imageSize(CGImageSourceRef source) {
    ScopedCF<CFDictionaryRef> properties(CGImageSourceCopyPropertiesAtIndex(source, 0, nullptr));
    if (!properties)
        return {};
    auto property = [&properties](CFStringRef key) {
        auto value = static_cast<CFNumberRef>(CFDictionaryGetValue(properties.get(), key));
        int number = 0;
        if (value && CFGetTypeID(value) == CFNumberGetTypeID() &&
            CFNumberGetValue(value, kCFNumberIntType, &number))
            return number;
        return 0;
    };
    return {property(kCGImagePropertyPixelWidth), property(kCGImagePropertyPixelHeight)};
}
}

bool macAvifAvailable() {
    static const bool supported = [] {
        ScopedCF<CFArrayRef> types(CGImageSourceCopyTypeIdentifiers());
        return types && CFArrayContainsValue(types.get(), CFRangeMake(0, CFArrayGetCount(types.get())), CFSTR("public.avif"));
    }();
    return supported;
}

QImage readMacAvif(const QString &path, int maxSide) {
    const auto encoded = QUrl::fromLocalFile(path).toEncoded();
    ScopedCF<CFURLRef> url(CFURLCreateWithBytes(nullptr, reinterpret_cast<const UInt8 *>(encoded.constData()),
                                             encoded.size(), kCFStringEncodingUTF8, nullptr));
    if (!url)
        return {};
    ScopedCF<CGImageSourceRef> source(CGImageSourceCreateWithURL(url.get(), nullptr));
    if (!source)
        return {};
    const auto type = CGImageSourceGetType(source.get());
    if (!type || !CFEqual(type, CFSTR("public.avif")))
        return {};
    const QSize size = imageSize(source.get());
    if (size.isEmpty())
        return {};
    const int fullSide = qMax(size.width(), size.height());
    const int pixelSide = maxSide > 0 ? qMin(maxSide, fullSide) : fullSide;
    const QSize outputSize = size.scaled(pixelSide, pixelSide, Qt::KeepAspectRatio).expandedTo(QSize(1, 1));
    const qint64 limit = QImageReader::allocationLimit();
    if (limit > 0 && qint64(outputSize.width()) * outputSize.height() > limit * 1024 * 1024 / 4)
        return {};
    ScopedCF<CFNumberRef> dimension(CFNumberCreate(nullptr, kCFNumberIntType, &pixelSide));
    const void *keys[] = {kCGImageSourceCreateThumbnailFromImageAlways, kCGImageSourceCreateThumbnailWithTransform,
                          kCGImageSourceThumbnailMaxPixelSize};
    const void *values[] = {kCFBooleanTrue, kCFBooleanTrue, dimension.get()};
    ScopedCF<CFDictionaryRef> options(CFDictionaryCreate(nullptr, keys, values, 3,
                                                        &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks));
    ScopedCF<CGImageRef> pixels(CGImageSourceCreateThumbnailAtIndex(source.get(), 0, options.get()));
    if (!pixels)
        return {};
    const auto width = CGImageGetWidth(pixels.get());
    const auto height = CGImageGetHeight(pixels.get());
    if (width > std::numeric_limits<int>::max() || height > std::numeric_limits<int>::max())
        return {};
    QImage image(int(width), int(height), QImage::Format_ARGB32_Premultiplied);
    if (image.isNull())
        return {};
    image.fill(Qt::transparent);
    ScopedCF<CGColorSpaceRef> color(CGColorSpaceCreateWithName(kCGColorSpaceSRGB));
    ScopedCF<CGContextRef> context(CGBitmapContextCreate(image.bits(), width, height, 8, image.bytesPerLine(),
                                                        color.get(), kCGBitmapByteOrder32Little | kCGImageAlphaPremultipliedFirst));
    if (!context)
        return {};
    CGContextDrawImage(context.get(), CGRectMake(0, 0, width, height), pixels.get());
    image.setColorSpace(QColorSpace::SRgb);
    return image;
}
