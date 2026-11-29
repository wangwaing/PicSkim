#include "macupdater.h"
#include "mainwindow.h"

#import <AppKit/AppKit.h>
#import <Sparkle/Sparkle.h>

#include <QCheckBox>
#include <QDialog>
#include <QDebug>
#include <QFile>
#include <QFileInfo>
#include <QLabel>
#include <QMenu>
#include <QMessageBox>
#include <QPointer>
#include <QPushButton>
#include <QStatusBar>
#include <QVBoxLayout>
#include <sys/mount.h>

namespace {
SPUStandardUpdaterController *controller;
QPointer<MainWindow> mainWindow;
bool updaterStarted = false;
QString pendingVersion;

QString bundlePath() {
    return QString::fromNSString(NSBundle.mainBundle.bundlePath);
}

bool canReplaceBundle() {
    const QString path = bundlePath();
    struct statfs volume {};
    // Resolve the actual APFS volume behind the app path, including firmlinks.
    return statfs(QFile::encodeName(path).constData(), &volume) == 0
        && !(volume.f_flags & MNT_RDONLY)
        && QFileInfo(QFileInfo(path).absolutePath()).isWritable()
        && !path.contains("/AppTranslocation/");
}

void checkForUpdates(MainWindow &window) {
    if (!canReplaceBundle()) {
        QMessageBox::information(&window, "检查更新",
            "请先将 PicSkim 拖到「应用程序」并从那里打开，再检查和安装更新。");
        return;
    }
    if (updaterStarted && controller.updater.canCheckForUpdates)
        [controller checkForUpdates:nil];
    else
        QMessageBox::information(&window, "检查更新", "更新服务正在启动或已有检查正在进行，请稍后重试。");
}
}

@interface PicSkimUpdateDelegate : NSObject <SPUUpdaterDelegate>
@end

@implementation PicSkimUpdateDelegate
- (void)updater:(SPUUpdater *)updater didFindValidUpdate:(SUAppcastItem *)item {
    qInfo() << "PicSkim update available:" << QString::fromNSString(item.displayVersionString);
}
- (void)updater:(SPUUpdater *)updater didAbortWithError:(NSError *)error {
    qWarning() << "PicSkim update check ended:" << QString::fromNSString(error.localizedDescription);
}
- (BOOL)updater:(SPUUpdater *)updater willInstallUpdateOnQuit:(SUAppcastItem *)item
    immediateInstallationBlock:(void (^)(void))immediateInstallationBlock {
    pendingVersion = QString::fromNSString(item.displayVersionString);
    qInfo() << "PicSkim update ready to install on quit:" << pendingVersion;
    if (mainWindow)
        mainWindow->statusBar()->showMessage(QString("新版 %1 已就绪，将在退出影见时安装。").arg(pendingVersion), 20000);
    return NO;
}
@end

static PicSkimUpdateDelegate *updateDelegate;

void MacUpdater::start() {
    if (updaterStarted || !canReplaceBundle())
        return;
    updateDelegate = [[PicSkimUpdateDelegate alloc] init];
    controller = [[SPUStandardUpdaterController alloc] initWithStartingUpdater:NO
        updaterDelegate:updateDelegate userDriverDelegate:nil];
    NSError *error = nil;
    updaterStarted = [controller.updater startUpdater:&error];
    if (!updaterStarted)
        qWarning() << "PicSkim could not start the updater:" << QString::fromNSString(error.localizedDescription);
    else
        qInfo() << "PicSkim updater started. Automatic download:" << controller.updater.automaticallyDownloadsUpdates;
}

void MacUpdater::addMenus(MainWindow &window) {
    mainWindow = &window;
    auto *about = window.addAboutMenu();
    auto *help = static_cast<QMenu *>(about->parent());
    auto *check = help->addAction("检查更新…");
    QObject::connect(check, &QAction::triggered, &window, [&window] { checkForUpdates(window); });
    QObject::connect(about, &QAction::triggered, &window, [&window] {
        auto *options = new QWidget;
        auto *layout = new QVBoxLayout(options);
        layout->setContentsMargins(0, 0, 0, 0);
        auto *autoUpdate = new QCheckBox("自动下载新版并安装替换旧版", options);
        const bool available = updaterStarted && canReplaceBundle();
        autoUpdate->setEnabled(available);
        autoUpdate->setChecked(available && controller.updater.automaticallyDownloadsUpdates);
        layout->addWidget(autoUpdate);
        QString hintText = "开启后，已下载的新版本会在退出应用时安装。";
        if (!available)
            hintText = canReplaceBundle() ? "更新服务暂不可用，可以在 GitHub 手动下载。"
                                          : "将应用移到「应用程序」后即可启用自动更新。";
        if (!pendingVersion.isEmpty())
            hintText = QString("新版 %1 已安排在退出时安装。此开关影响后续更新。").arg(pendingVersion);
        auto *hint = new QLabel(hintText, options);
        hint->setWordWrap(true);
        layout->addWidget(hint);
        auto *button = new QPushButton("检查更新…", options);
        layout->addWidget(button, 0, Qt::AlignLeft);

        auto *dialog = window.createAboutDialog(options);
        QObject::connect(autoUpdate, &QCheckBox::toggled, dialog, [](bool enabled) {
            controller.updater.automaticallyDownloadsUpdates = enabled;
        });
        QObject::connect(button, &QPushButton::clicked, dialog, [&window, dialog] {
            dialog->close();
            checkForUpdates(window);
        });
        dialog->show();
    });
}
