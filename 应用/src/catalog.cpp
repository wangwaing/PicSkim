#include "catalog.h"
#include <QDir>
#include <QFileInfo>
#include <QImageReader>
#include <QCollator>
#include <QLocale>
#include <QPainter>
#include <QSvgRenderer>
#ifdef Q_OS_MACOS
#include "macimageio.h"
#endif
#include <algorithm>

namespace {
bool imageSuffixSupported(const QByteArray &suffix, const QList<QByteArray> &formats) {
    if (suffix == "svg" || (suffix == "jpe" && formats.contains("jpeg")))
        return true;
#ifdef Q_OS_MACOS
    if (suffix == "avif" && macAvifAvailable())
        return true;
#endif
    return formats.contains(suffix);
}

QImage readSvg(const QString &path, int maxSide) {
    QSvgRenderer renderer(path);
    if (!renderer.isValid())
        return {};
#if QT_VERSION >= QT_VERSION_CHECK(6, 7, 0)
    renderer.setAnimationEnabled(false);
#endif
    QSize size = renderer.defaultSize();
    if (maxSide > 0 && qMax(size.width(), size.height()) > maxSide)
        size.scale(maxSide, maxSide, Qt::KeepAspectRatio);
    size = size.expandedTo(QSize(1, 1));
    const qint64 limit = QImageReader::allocationLimit();
    if (limit > 0 && qint64(size.width()) * size.height() > limit * 1024 * 1024 / 4)
        return {};
    QImage image(size, QImage::Format_ARGB32_Premultiplied);
    if (!image.isNull()) {
        image.fill(Qt::transparent);
        QPainter painter(&image);
        renderer.render(&painter);
    }
    return image;
}
}
bool Catalog::open(const QString &path) {
    QFileInfo input(path);
    if (!input.exists() || !input.isReadable()) { error_ = "无法访问所选位置，请检查文件是否存在及访问权限。"; return false; }
    QDir dir(input.isDir() ? input.absoluteFilePath() : input.absolutePath());
    if (input.isDir() && !dir.isReadable()) { error_ = "没有读取此文件夹的权限。"; return false; }
    const auto formats = QImageReader::supportedImageFormats();
    if (!input.isDir() && (!input.isFile() || !imageSuffixSupported(input.suffix().toLower().toLatin1(), formats))) {
        error_ = "当前开发版尚不支持这种文件格式。"; return false;
    }
    QStringList files;
    for (const auto &info : dir.entryInfoList(QDir::Files | QDir::Readable, QDir::NoSort)) {
        if (imageSuffixSupported(info.suffix().toLower().toLatin1(), formats))
            files << info.absoluteFilePath();
    }
    if (!input.isDir() && !files.contains(input.absoluteFilePath())) {
        files.append(input.absoluteFilePath());
    }
    QCollator collator(QLocale("zh_CN")); collator.setNumericMode(true); collator.setCaseSensitivity(Qt::CaseInsensitive);
    std::sort(files.begin(), files.end(), [&collator](const QString &a, const QString &b) {
        const int order = collator.compare(QFileInfo(a).fileName(), QFileInfo(b).fileName());
        return order == 0 ? a < b : order < 0;
    });
    files_ = files; directory_ = dir.absolutePath(); error_.clear();
    current_ = files_.isEmpty() ? -1 : input.isDir() ? 0 : files_.indexOf(input.absoluteFilePath());
    return true;
}
void Catalog::select(int index) { if(index >= 0 && index < files_.size()) current_ = index; }
void Catalog::step(int delta) { if(!files_.isEmpty()) current_ = qBound(0, current_ + delta, int(files_.size()) - 1); }
QString Catalog::currentPath() const { return current_ < 0 ? QString() : files_.value(current_); }
QImage readImage(const QString &path, QString *error, int maxSide) {
    const QString suffix = QFileInfo(path).suffix().toLower();
    if (suffix == "svg") {
        const QImage image = readSvg(path, maxSide);
        if (error)
            *error = image.isNull() ? QString("无法读取 SVG 图片") : QString();
        return image;
    }
    QImageReader reader(path); reader.setAutoTransform(true);
    if(maxSide > 0) {
        const QSize size = reader.size();
        if(size.isValid() && qMax(size.width(),size.height()) > maxSide)
            reader.setScaledSize(size.scaled(maxSide,maxSide,Qt::KeepAspectRatio));
    }
    QImage image = reader.read();
#ifdef Q_OS_MACOS
    if (image.isNull() && suffix == "avif")
        image = readMacAvif(path, maxSide);
#endif
    if(error) *error = image.isNull() ? QString("无法读取图片：%1").arg(reader.errorString()) : QString();
    return image;
}
