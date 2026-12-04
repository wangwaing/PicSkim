#pragma once

#include <QRect>
#include <QString>

class QWidget;
class QAction;

namespace MacWindowChrome {
struct Overlays {
    QRect title, status, pin, previous, next, info;
    QString statusText, folderName, folderPath, infoText;
};

struct Commands {
    QAction *pin;
    QAction *previous;
    QAction *next;
    QAction *folder;
};

int titleBarHeight(QWidget &widget);
void update(QWidget &widget, const Overlays &overlays, const Commands &commands);
void scrollInfo(QWidget &widget, int distance);
}
