#include "macimageio.h"

#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CoreGraphics.h>
#include <ImageIO/ImageIO.h>
#include <QColorSpace>
#include <QDateTime>
#include <QImageReader>
#include <QUrl>
#include <QStringList>
#include <QVector>
#include <algorithm>
#include <cmath>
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

CFDictionaryRef group(CFDictionaryRef dictionary, CFStringRef key) {
    const auto value = CFDictionaryGetValue(dictionary, key);
    return value && CFGetTypeID(value) == CFDictionaryGetTypeID() ? static_cast<CFDictionaryRef>(value) : nullptr;
}

CFTypeRef lookup(CFDictionaryRef dictionary, CFStringRef key) {
    return dictionary ? CFDictionaryGetValue(dictionary, key) : nullptr;
}

QString stringValue(CFTypeRef value) {
    return value && CFGetTypeID(value) == CFStringGetTypeID()
        ? QString::fromCFString(static_cast<CFStringRef>(value)).trimmed() : QString();
}

std::optional<double> numberValue(CFTypeRef value) {
    if (value && CFGetTypeID(value) == CFArrayGetTypeID()) {
        const auto array = static_cast<CFArrayRef>(value);
        value = CFArrayGetCount(array) ? CFArrayGetValueAtIndex(array, 0) : nullptr;
    }
    double result = 0;
    if (value && CFGetTypeID(value) == CFNumberGetTypeID() &&
        CFNumberGetValue(static_cast<CFNumberRef>(value), kCFNumberDoubleType, &result) && std::isfinite(result))
        return result;
    return {};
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

MacPhotoMetadata readMacImageMetadata(const QString &path) {
    MacPhotoMetadata result;
    const auto source = imageSource(path);
    if (!source || CGImageSourceGetCount(source.get()) == 0)
        return result;
    const auto primary = CGImageSourceGetPrimaryImageIndex(source.get());
    const ScopedCF<CFDictionaryRef> properties(CGImageSourceCopyPropertiesAtIndex(source.get(), primary, nullptr));
    if (!properties)
        return result;
    const auto root = properties.get();
    const auto exif = group(root, kCGImagePropertyExifDictionary);
    const auto tiff = group(root, kCGImagePropertyTIFFDictionary);
    const auto gps = group(root, kCGImagePropertyGPSDictionary);
    auto add = [&result](const QString &label, const QString &value) {
        if (!value.isEmpty())
            result.capture.append({label, value});
    };
    result.profile = stringValue(lookup(root, kCGImagePropertyProfileName));
    auto date = stringValue(lookup(exif, kCGImagePropertyExifDateTimeOriginal));
    if (date.isEmpty())
        date = stringValue(lookup(exif, kCGImagePropertyExifDateTimeDigitized));
    if (!date.isEmpty()) {
        const auto time = QDateTime::fromString(date, "yyyy:MM:dd HH:mm:ss");
        if (time.isValid())
            date = time.toString("yyyy-MM-dd HH:mm:ss");
        const auto offset = stringValue(lookup(exif, kCGImagePropertyExifOffsetTimeOriginal));
        if (!offset.isEmpty())
            date += " " + offset;
    }
    add("拍摄时间", date);
    const auto make = stringValue(lookup(tiff, kCGImagePropertyTIFFMake));
    const auto model = stringValue(lookup(tiff, kCGImagePropertyTIFFModel));
    add("相机型号", model.isEmpty() ? make : (make.isEmpty() || model.startsWith(make, Qt::CaseInsensitive) ? model : make + " " + model));
    add("镜头", stringValue(lookup(exif, kCGImagePropertyExifLensModel)));
    if (const auto aperture = numberValue(lookup(exif, kCGImagePropertyExifFNumber)))
        add("光圈", "ƒ/" + QString::number(*aperture, 'g', 4));
    if (const auto focal = numberValue(lookup(exif, kCGImagePropertyExifFocalLength)))
        add("焦距", QString::number(*focal, 'g', 5) + " mm");
    if (const auto seconds = numberValue(lookup(exif, kCGImagePropertyExifExposureTime))) {
        const auto denominator = *seconds > 0 ? 1 / *seconds : 0;
        const auto rounded = std::round(denominator);
        const auto text = *seconds < 1 && rounded > 0 && std::abs(denominator - rounded) < 0.025
            ? "1/" + QString::number(rounded, 'f', 0) : QString::number(*seconds, 'g', 5);
        add("快门", text + " 秒");
    }
    auto iso = numberValue(lookup(exif, kCGImagePropertyExifISOSpeedRatings));
    if (!iso)
        iso = numberValue(lookup(exif, kCGImagePropertyExifISOSpeed));
    if (iso)
        add("ISO", QString::number(*iso, 'g', 8));
    if (const auto whiteBalance = numberValue(lookup(exif, kCGImagePropertyExifWhiteBalance))) {
        if (*whiteBalance == 0 || *whiteBalance == 1)
            add("白平衡", *whiteBalance == 0 ? "自动" : "手动");
    }
    auto lat = numberValue(lookup(gps, kCGImagePropertyGPSLatitude));
    auto lon = numberValue(lookup(gps, kCGImagePropertyGPSLongitude));
    if (lat && lon && std::abs(*lat) <= 90 && std::abs(*lon) <= 180) {
        if (stringValue(lookup(gps, kCGImagePropertyGPSLatitudeRef)).compare("S", Qt::CaseInsensitive) == 0)
            *lat = -std::abs(*lat);
        if (stringValue(lookup(gps, kCGImagePropertyGPSLongitudeRef)).compare("W", Qt::CaseInsensitive) == 0)
            *lon = -std::abs(*lon);
        result.coordinates = QPointF(*lon, *lat);
    }
    QStringList lines;
    appendProperties(lines, root, {}, 0);
    result.details = lines.join('\n');
    return result;
}
