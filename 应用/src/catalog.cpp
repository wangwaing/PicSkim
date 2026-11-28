#include "catalog.h"
#include <QDir>
#include <QFileInfo>
#include <QImageReader>
#include <QCollator>
#include <QLocale>
#include <algorithm>
bool Catalog::open(const QString &path) {
    QFileInfo input(path);
    if (!input.exists() || !input.isReadable()) { error_ = "无法访问所选位置，请检查文件是否存在及访问权限。"; return false; }
    QDir dir(input.isDir() ? input.absoluteFilePath() : input.absolutePath());
    if (!dir.isReadable()) { error_ = "没有读取此文件夹的权限。"; return false; }
    const auto formats = QImageReader::supportedImageFormats();
    QStringList files;
    for (const auto &info : dir.entryInfoList(QDir::Files | QDir::Readable, QDir::NoSort)) {
        if (formats.contains(info.suffix().toLower().toLatin1())) files << info.absoluteFilePath();
    }
    if (!input.isDir() && !files.contains(input.absoluteFilePath())) {
        error_ = "当前开发版尚不支持这种文件格式。"; return false;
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
    QImageReader reader(path); reader.setAutoTransform(true);
    if(maxSide > 0) {
        const QSize size = reader.size();
        if(size.isValid() && qMax(size.width(),size.height()) > maxSide)
            reader.setScaledSize(size.scaled(maxSide,maxSide,Qt::KeepAspectRatio));
    }
    QImage image = reader.read();
    if(error) *error = image.isNull() ? QString("无法读取图片：%1").arg(reader.errorString()) : QString();
    return image;
}
