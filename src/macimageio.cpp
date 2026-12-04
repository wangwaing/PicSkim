#include "macimageio.h"

#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CoreGraphics.h>
#include <ImageIO/ImageIO.h>
#include <QColorSpace>
#include <QImageReader>
#include <QUrl>
#include <QStringList>
#include <QVector>
#include <algorithm>
#include <limits>
#include <memory>
#include <type_traits>

namespace {
struct CfRelease {
    void operator()(CFTypeRef value) const { CFRelease(value); }
};

template <class Ref>
using ScopedCF = std::unique_ptr<std::remove_pointer_t<Ref>, CfRelease>;

ScopedCF<CGImageSourceRef> imageSource(const QString &path) {
    const auto encoded = QUrl::fromLocalFile(path).toEncoded();
    ScopedCF<CFURLRef> url(CFURLCreateWithBytes(nullptr, reinterpret_cast<const UInt8 *>(encoded.constData()),
                                            encoded.size(), kCFStringEncodingUTF8, nullptr));
    return ScopedCF<CGImageSourceRef>(url ? CGImageSourceCreateWithURL(url.get(), nullptr) : nullptr);
}

void appendProperties(QStringList &lines, CFTypeRef value, const QString &label, int depth) {
    const QString indent(depth * 2, QChar(' '));
    const auto type = CFGetTypeID(value);
    if (type == CFDictionaryGetTypeID()) {
        auto dictionary = static_cast<CFDictionaryRef>(value);
        QVector<const void *> keys(CFDictionaryGetCount(dictionary));
        CFDictionaryGetKeysAndValues(dictionary, keys.data(), nullptr);
        std::sort(keys.begin(), keys.end(), [](const void *a, const void *b) {
            return CFStringCompare(static_cast<CFStringRef>(a), static_cast<CFStringRef>(b), 0) == kCFCompareLessThan;
        });
        if (!label.isEmpty())
            lines << indent + label;
        for (const void *key : keys)
            appendProperties(lines, CFDictionaryGetValue(dictionary, key), QString::fromCFString(static_cast<CFStringRef>(key)), depth + !label.isEmpty());
    } else if (type == CFArrayGetTypeID()) {
        auto array = static_cast<CFArrayRef>(value);
        lines << indent + label;
        for (CFIndex index = 0; index < CFArrayGetCount(array); ++index)
            appendProperties(lines, CFArrayGetValueAtIndex(array, index), QString::number(index + 1), depth + 1);
    } else {
        QString text;
        if (type == CFStringGetTypeID())
            text = QString::fromCFString(static_cast<CFStringRef>(value));
        else if (type == CFDataGetTypeID())
            text = QString("二进制数据（%1 字节）").arg(CFDataGetLength(static_cast<CFDataRef>(value)));
        else if (type == CFNumberGetTypeID()) {
            auto number = static_cast<CFNumberRef>(value);
            if (CFNumberIsFloatType(number)) {
                double numeric = 0;
                CFNumberGetValue(number, kCFNumberDoubleType, &numeric);
                text = QString::number(numeric, 'g', 15);
            } else {
                qint64 numeric = 0;
                CFNumberGetValue(number, kCFNumberSInt64Type, &numeric);
                text = QString::number(numeric);
            }
        }
        else {
            ScopedCF<CFStringRef> description(CFCopyDescription(value));
            text = QString::fromCFString(description.get());
        }
        lines << indent + label + ": " + text;
    }
}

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
    const auto source = imageSource(path);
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

QString readMacImageMetadata(const QString &path) {
    const auto source = imageSource(path);
    if (!source || CGImageSourceGetCount(source.get()) == 0)
        return {};
    const auto primary = CGImageSourceGetPrimaryImageIndex(source.get());
    const ScopedCF<CFDictionaryRef> properties(CGImageSourceCopyPropertiesAtIndex(source.get(), primary, nullptr));
    QStringList lines;
    if (properties)
        appendProperties(lines, properties.get(), {}, 0);
    return lines.join('\n');
}
