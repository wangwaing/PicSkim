#pragma once

class QWidget;

namespace MacWindowChrome {
int titleBarHeight(QWidget &widget);
void update(QWidget &widget, bool titleVisible, bool onTop);
}
