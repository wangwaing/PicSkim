#pragma once
#include <QMainWindow>
#include <QFuture>
#include <QPointer>
#include <QThreadPool>
#include <functional>
#include <array>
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
class QFileDialog;
class QMenu;
class QDropEvent;
class QStatusBar;
class QTimer;
#ifdef Q_OS_MACOS
#include "macwindowchrome.h"
#include <QElapsedTimer>
inline constexpr auto keepRunningInDockSetting = "mac/keepRunningInDock";
#endif
class MainWindow : public QMainWindow {
    Q_OBJECT
public:
    explicit MainWindow(QWidget *parent = nullptr);
    bool openPath(const QString &path);
    void chooseImage();
    QMenu *addSettingsMenus(std::function<QDialog *()> makeDialog);
    QDialog *createSettingsDialog(QWidget *associations = nullptr, QWidget *updates = nullptr);
    void setMode(int mode);
    void showStatusMessage(const QString &message, int timeout);
    int mode() const { return mode_; }
    ImageCanvas *canvas() const { return canvas_; }
protected:
    bool eventFilter(QObject *, QEvent *) override;
    void dragEnterEvent(QDragEnterEvent *) override;
    void dragMoveEvent(QDragMoveEvent *) override;
    void dropEvent(QDropEvent *) override;
    void closeEvent(QCloseEvent *) override;
#ifdef Q_OS_MACOS
    bool event(QEvent *event) override;
    void showEvent(QShowEvent *) override;
    void hideEvent(QHideEvent *) override;
#endif
private:
    bool handleFileDrag(QDropEvent *);
    void choose(bool folder);
    void clearImage();
    void startCatalogScan();
    void showCurrent();
    void step(int delta);
    void updateStatus();
#ifdef Q_OS_MACOS
    void updateWindowChrome();
    void scheduleWindowChrome();
    void loadPhotoCard();
    void placeImageWindow(const QSize &imageSize);
    void growImageWindow(double scale);
    std::array<QAction *, 3> modeActions_{};
    QTimer *chromeTimer_ = nullptr;
    QTimer *statusTimer_;
    QTimer *zoomHintTimer_;
    QAction *pinAction_;
    QAction *folderAction_;
    QString statusText_, transientStatus_, zoomText_;
    QElapsedTimer zoomPulse_;
    MacWindowChrome::PhotoCard photoCard_;
    QThreadPool photoPool_;
    QFuture<void> photoTask_;
    bool photoPending_ = false;
    bool infoHeld_ = false;
#endif
    Catalog catalog_;
    ImageCanvas *canvas_;
    ImageListModel *model_;
    ImageDelegate *delegate_;
    QListView *list_;
    QStackedWidget *stack_;
    QComboBox *modes_ = nullptr;
#ifndef Q_OS_MACOS
    QStatusBar *statusStrip_;
    QLabel *status_;
#endif
    QPointer<QDialog> settingsDialog_;
    QPointer<QFileDialog> fileDialog_;
    QAction *previous_, *next_, *zoomIn_, *zoomOut_, *fit_, *actual_, *rotate_;
    QThreadPool decodePool_;
    QFuture<void> decodeTask_;
    QThreadPool catalogPool_;
    QFuture<QStringList> catalogScan_;
    bool catalogScanPending_ = false;
    int catalogGeneration_ = 0;
    int mode_=0, loadGeneration_=0;
    QSize currentSize_;
    QString loadedPath_;
};
