#pragma once

#include <QRect>
#include <QImage>
#include <QString>
#include <functional>
#include "macimageio.h"

class QWidget;
class QAction;

namespace MacWindowChrome {
struct PhotoCard {
    QString filename;
    QString folderPath;
    QImage thumbnail;
    QList<QPair<QString, QString>> file;
    MacPhotoMetadata metadata;
};

struct Overlays {
    QRect title, status, pin, previous, next, zoom;
    QString statusText, folderName, folderPath, zoomText;
    bool zoomEmphasized = false;
    const PhotoCard *photo = nullptr;
};

struct Commands {
    QAction *pin;
    QAction *previous;
    QAction *next;
    QAction *folder;
};

void showBackdrop(QWidget &widget);
void trackPointer(QWidget &widget, std::function<void()> changed);
int titleBarHeight(QWidget &widget);
void update(QWidget &widget, const Overlays &overlays, const Commands &commands);
void scrollInfo(QWidget &widget, int distance);
void hideInfo(QWidget &widget);
}
