#include <QApplication>
#include <QAction>
#include <QDialog>
#include <QFileOpenEvent>
#include <QImageReader>
#include "mainwindow.h"
#ifdef Q_OS_MACOS
#include <QTimer>
#include "macupdater.h"
#endif
class Application : public QApplication {
public:
    using QApplication::QApplication;
    MainWindow *window=nullptr;
    bool event(QEvent *event) override {
        if(event->type()==QEvent::FileOpen && window) {window->openPath(static_cast<QFileOpenEvent *>(event)->file());window->show();window->raise();return true;}
        return QApplication::event(event);
    }
};
int main(int argc,char **argv) {
    Application app(argc,argv);
    // Keep the existing settings keys so upgrades retain saved window geometry.
    app.setApplicationName("LightView");
    app.setOrganizationName("LightViewLocal");
    app.setApplicationDisplayName("影见 PicSkim");
    app.setApplicationVersion(PICSKIM_VERSION);
    QImageReader::setAllocationLimit(256);
    MainWindow window; app.window=&window;
#ifdef Q_OS_MACOS
    MacUpdater::addMenus(window);
    QTimer::singleShot(0, &app, MacUpdater::start);
#else
    QObject::connect(window.addAboutMenu(), &QAction::triggered, &window, [&window] {
        window.createAboutDialog()->show();
    });
#endif
    window.show();
    if(app.arguments().size()>1)window.openPath(app.arguments().at(1));
    return app.exec();
}
