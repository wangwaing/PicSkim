#pragma once

#include <QImage>

bool macAvifAvailable();
QImage readMacAvif(const QString &path, int maxSide);
