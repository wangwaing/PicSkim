#pragma once
#include <QMainWindow>
#include <QThreadPool>
#include "catalog.h"
class ImageCanvas;
class ImageListModel;
class ImageDelegate;
class QListView;
class QStackedWidget;
class QLabel;
class QComboBox;
class QAction;
class QDialog;
class MainWindow : public QMainWindow {
    Q_OBJECT
public:
    explicit MainWindow(QWidget *parent = nullptr);
    bool openPath(const QString &path);
    QAction *addAboutMenu();
    QDialog *createAboutDialog(QWidget *options = nullptr);
    void setMode(int mode);
    int mode() const { return mode_; }
    ImageCanvas *canvas() const { return canvas_; }
protected:
    void dragEnterEvent(QDragEnterEvent *) override;
    void dropEvent(QDropEvent *) override;
    void closeEvent(QCloseEvent *) override;
private:
    void choose(bool folder);
    void showCurrent();
    void step(int delta);
    void updateStatus();
    Catalog catalog_;
    ImageCanvas *canvas_;
    ImageListModel *model_;
    ImageDelegate *delegate_;
    QListView *list_;
    QStackedWidget *stack_;
    QComboBox *modes_;
    QLabel *status_;
    QAction *previous_, *next_, *zoomIn_, *zoomOut_, *fit_, *actual_, *rotate_;
    QThreadPool decodePool_;
    int mode_=0, loadGeneration_=0;
    QSize currentSize_;
    QString loadedPath_;
};
