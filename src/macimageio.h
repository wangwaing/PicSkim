#pragma once

#include <QImage>
#include <QList>
#include <QPointF>
#include <optional>

struct MacPhotoMetadata {
    QString profile;
    QList<QPair<QString, QString>> capture;
    std::optional<QPointF> coordinates; // Longitude, latitude.
    QString details;
};

bool macAvifAvailable();
QImage readMacAvif(const QString &path, int maxSide);
MacPhotoMetadata readMacImageMetadata(const QString &path);
