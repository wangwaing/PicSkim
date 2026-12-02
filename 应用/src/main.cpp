#include <QApplication>
#include <QDialog>
#include <QFileOpenEvent>
#include <QImageReader>
#include <QSettings>
#include <utility>
#include "mainwindow.h"
#ifdef Q_OS_MACOS
#include <QTimer>
#include "macupdater.h"
#include "macassociations.h"
#endif
class Application : public QApplication {
public:
    using QApplication::QApplication;
    void setWindow(MainWindow &mainWindow) {
        window = &mainWindow;
#ifdef Q_OS_MACOS
        // Qt Cocoa emits ApplicationActive on a Dock reopen, even when already active.
        connect(this, &QGuiApplication::applicationStateChanged, &mainWindow, [this](Qt::ApplicationState state) {
            if (state != Qt::ApplicationActive || window->isVisible() || quitOnLastWindowClosed())
                return;
            // Let a system file-open event show its image before offering the chooser.
            QTimer::singleShot(0, window, [this] {
                if (!window->isVisible() && !quitOnLastWindowClosed())
                    window->chooseImage();
            });
        });
#endif
        if (!pendingOpen.isEmpty()) {
            const QString path = std::exchange(pendingOpen, QString());
            openFromSystem(path);
        }
    }
protected:
    bool event(QEvent *event) override {
        if (event->type() == QEvent::FileOpen) {
            const auto *fileEvent = static_cast<QFileOpenEvent *>(event);
            const QString path = fileEvent->file().isEmpty() ? fileEvent->url().toLocalFile() : fileEvent->file();
            if (!path.isEmpty()) {
                if (window)
                    openFromSystem(path);
                else
                    pendingOpen = path;
            }
            return true;
        }
        return QApplication::event(event);
    }
private:
    void openFromSystem(const QString &path) {
        window->openPath(path);
        showMainWindow();
    }
    void showMainWindow() {
        if (window->isMinimized())
            window->showNormal();
        else
            window->show();
        window->raise();
        window->activateWindow();
    }
    QPointer<MainWindow> window;
    QString pendingOpen;
};
int main(int argc,char **argv) {
    Application app(argc,argv);
    // Keep the existing settings keys so upgrades retain saved window geometry.
    app.setApplicationName("LightView");
    app.setOrganizationName("LightViewLocal");
    app.setApplicationDisplayName("影见 PicSkim");
    app.setApplicationVersion(PICSKIM_VERSION);
    QImageReader::setAllocationLimit(256);
    MainWindow window;
#ifdef Q_OS_MACOS
    app.setQuitOnLastWindowClosed(!QSettings().value(keepRunningInDockSetting, true).toBool());
    MacUpdater::addMenus(window);
    QTimer::singleShot(0, &app, MacUpdater::start);
    QTimer::singleShot(0, &app, MacAssociations::registerIfEnabled);
#else
    window.addSettingsMenus([&window] { return window.createSettingsDialog(); });
#endif
    app.setWindow(window);
    window.show();
    if (app.arguments().size() > 1 && !app.arguments().at(1).startsWith('-'))
        window.openPath(app.arguments().at(1));
    return app.exec();
}
