#include "catalog.h"
#include <QDir>
#include <QDirIterator>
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
    if (!prepare(path))
        return false;
    applyScan(scan());
    return true;
}
bool Catalog::canOpen(const QString &path) {
    const QFileInfo input(path);
    return input.isReadable() && (input.isDir() ||
        (input.isFile() && imageSuffixSupported(input.suffix().toLower().toLatin1(), QImageReader::supportedImageFormats())));
}
bool Catalog::prepare(const QString &path) {
    QFileInfo input(path);
    if (!input.exists() || !input.isReadable()) { error_ = "无法访问所选位置，请检查文件是否存在及访问权限。"; return false; }
    if (!canOpen(path)) {
        error_ = "当前开发版尚不支持这种文件格式。"; return false;
    }
    const bool directory = input.isDir();
    directory_ = directory ? input.absoluteFilePath() : input.absolutePath();
    files_ = directory ? QStringList{} : QStringList{input.absoluteFilePath()};
    current_ = files_.isEmpty() ? -1 : 0;
    error_.clear();
    return true;
}
QStringList Catalog::scan(const std::function<bool()> &canceled) const {
    const auto formats = QImageReader::supportedImageFormats();
    const QString selected = currentPath();
    QStringList names;
    QDirIterator entries(directory_, QDir::Files | QDir::Readable);
    while (entries.hasNext()) {
        if (canceled && canceled())
            return {};
        entries.next();
        if (imageSuffixSupported(entries.fileInfo().suffix().toLower().toLatin1(), formats))
            names.append(entries.fileName());
    }
    if (!selected.isEmpty() && !names.contains(QFileInfo(selected).fileName()))
        names.append(QFileInfo(selected).fileName());
    if (canceled && canceled())
        return {};
    QCollator collator(QLocale("zh_CN")); collator.setNumericMode(true); collator.setCaseSensitivity(Qt::CaseInsensitive);
    std::sort(names.begin(), names.end(), [&collator](const QString &a, const QString &b) {
        const int order = collator.compare(a, b);
        return order == 0 ? a < b : order < 0;
    });
    const QDir directory(directory_);
    for (auto &name : names)
        name = directory.absoluteFilePath(name);
    return names;
}
void Catalog::applyScan(QStringList files) {
    const auto selected = currentPath();
    files_ = std::move(files);
    current_ = files_.isEmpty() ? -1 : selected.isEmpty() ? 0 : files_.indexOf(selected);
}
void Catalog::select(int index) { if(index >= 0 && index < files_.size()) current_ = index; }
void Catalog::step(int delta) {
    if (files_.isEmpty())
        return;
#ifdef Q_OS_MACOS
    const qsizetype count = files_.size();
    const qsizetype index = (qsizetype(current_) + delta) % count;
    current_ = int(index < 0 ? index + count : index);
#else
    current_ = qBound(0, current_ + delta, int(files_.size()) - 1);
#endif
}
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
            reader.setScaledSize(size.scaled(maxSide,maxSide,Qt::KeepAspectRatio).expandedTo(QSize(1,1)));
    }
    QImage image = reader.read();
#ifdef Q_OS_MACOS
    if (image.isNull() && suffix == "avif")
        image = readMacAvif(path, maxSide);
#endif
    if (maxSide > 0 && qMax(image.width(), image.height()) > maxSide) {
        const auto preview = image.size().scaled(maxSide, maxSide, Qt::KeepAspectRatio).expandedTo(QSize(1,1));
        image = image.scaled(preview, Qt::IgnoreAspectRatio, Qt::SmoothTransformation);
    }
    if(error) *error = image.isNull() ? QString("无法读取图片：%1").arg(reader.errorString()) : QString();
    return image;
}
