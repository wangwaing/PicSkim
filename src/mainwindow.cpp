#include "mainwindow.h"
#include "imagecanvas.h"
#include "imagelistmodel.h"
#include <QLoggingCategory>
#include <QColorSpace>
#include <QtWidgets>
#include <QtConcurrent>
#ifdef Q_OS_MACOS
#include "macwindowchrome.h"
#include "macimageio.h"

namespace {
class GlassSettingsDialog final : public QDialog {
public:
    explicit GlassSettingsDialog(QWidget *parent) : QDialog(parent) {
        setWindowFlag(Qt::ExpandedClientAreaHint);
        setWindowFlag(Qt::NoTitleBarBackgroundHint);
        setAttribute(Qt::WA_TranslucentBackground);
    }

protected:
    void showEvent(QShowEvent *event) override {
        QDialog::showEvent(event);
        MacWindowChrome::showBackdrop(*this);
    }
};
}
#endif
Q_LOGGING_CATEGORY(imageOpenLog, "picskim.imageopen", QtWarningMsg)
MainWindow::MainWindow(QWidget *parent) : QMainWindow(parent) {
    setWindowTitle("影见 PicSkim · 开发版"); resize(1100,760); setAcceptDrops(true); decodePool_.setMaxThreadCount(1);
    catalogPool_.setMaxThreadCount(1);
#ifdef Q_OS_MACOS
    photoPool_.setMaxThreadCount(1);
#if QT_VERSION >= QT_VERSION_CHECK(6, 9, 0)
    setWindowFlag(Qt::ExpandedClientAreaHint);
    setWindowFlag(Qt::NoTitleBarBackgroundHint);
#endif
    setAttribute(Qt::WA_ContentsMarginsRespectsSafeArea, false);
    setAttribute(Qt::WA_TranslucentBackground);
    QToolBar *bar = nullptr;
#else
    auto *bar=addToolBar("浏览"); bar->setMovable(false); bar->setIconSize({20,20});
#endif
    auto add=[this,bar](const QString &name, const QKeySequence &key, auto fn) {
        auto *action = new QAction(name, this);
        action->setShortcut(key);
        if (bar)
            bar->addAction(action);
        connect(action, &QAction::triggered, this, fn);
        return action;
    };
    auto *file=menuBar()->addMenu("文件");
    file->addAction(add("打开图片",QKeySequence::Open,[this]{chooseImage();}));
    file->addAction(add("打开文件夹",QKeySequence("Ctrl+Shift+O"),[this]{choose(true);}));
    if (bar)
        bar->addSeparator();
    previous_=add("上一张",QKeySequence(Qt::Key_Left),[this]{step(-1);});
    next_=add("下一张",QKeySequence(Qt::Key_Right),[this]{step(1);});
    const QStringList modeLabels{"缩略图", "单张", "连续浏览"};
    if (bar) {
        modes_ = new QComboBox;
        modes_->addItems(modeLabels);
        bar->addWidget(modes_);
        bar->addSeparator();
    }
    zoomOut_=add("−",QKeySequence("Ctrl+-"),[this]{canvas_->zoomBy(1/1.25);});
    zoomIn_=add("＋",QKeySequence("Ctrl+="),[this]{canvas_->zoomBy(1.25);});
    fit_=add("适配",QKeySequence("Ctrl+0"),[this]{canvas_->fit();});
    actual_=add("原始大小",QKeySequence("Ctrl+1"),[this]{canvas_->actualSize();});
    rotate_=add("旋转",QKeySequence("Ctrl+R"),[this]{canvas_->rotate();});
    auto *view=menuBar()->addMenu("查看");
#ifdef Q_OS_MACOS
    auto *modeMenu = view->addMenu("浏览模式");
    auto *modeGroup = new QActionGroup(this);
    for (int mode = 0; mode < int(modeActions_.size()); ++mode) {
        auto *action = add(modeLabels.at(mode), {}, [this, mode] { setMode(mode); });
        action->setCheckable(true);
        modeGroup->addAction(action);
        modeMenu->addAction(action);
        modeActions_[mode] = action;
    }
    view->addSeparator();
#endif
    for(auto *action:{previous_,next_,zoomIn_,zoomOut_,fit_,actual_,rotate_}) view->addAction(action);
    view->addAction(add("全屏",QKeySequence("Ctrl+Shift+F"),[this]{isFullScreen()?showNormal():showFullScreen();}));
    auto *locate=new QAction("在文件夹中显示",this); connect(locate,&QAction::triggered,this,[this] {
        if(catalog_.currentPath().isEmpty()) return;
#ifdef Q_OS_MACOS
        QProcess::startDetached("/usr/bin/open",{"-R",catalog_.currentPath()});
#else
        QDesktopServices::openUrl(QUrl::fromLocalFile(catalog_.directory()));
#endif
    }); file->addAction(locate); addAction(locate); setContextMenuPolicy(Qt::ActionsContextMenu);
    auto *escape=new QShortcut(QKeySequence(Qt::Key_Escape),this);
    connect(escape,&QShortcut::activated,this,[this]{if(isFullScreen())showNormal();else setMode(0);});
    auto *gridKey=new QShortcut(QKeySequence("Ctrl+2"),this); connect(gridKey,&QShortcut::activated,this,[this]{setMode(0);});
    stack_=new QStackedWidget; setCentralWidget(stack_);
    model_=new ImageListModel(this); list_=new QListView; list_->setModel(model_); list_->setUniformItemSizes(false);
    list_->setSpacing(4); list_->setResizeMode(QListView::Adjust); list_->setSelectionMode(QAbstractItemView::SingleSelection);
    list_->setVerticalScrollMode(QAbstractItemView::ScrollPerPixel); list_->setHorizontalScrollBarPolicy(Qt::ScrollBarAlwaysOff);
#ifdef Q_OS_MACOS
    list_->setStyleSheet("QListView {background:transparent; border:0; padding:8px;}");
    list_->viewport()->setAutoFillBackground(false);
#else
    list_->setStyleSheet("QListView {background:#17191d; border:0; padding:8px;}");
#endif
    delegate_=new ImageDelegate(model_,list_); list_->setItemDelegate(delegate_); stack_->addWidget(list_);
    auto *previewLayout = new QTimer(this);
    previewLayout->setSingleShot(true);
    previewLayout->setInterval(16);
    connect(model_, &ImageListModel::previewSizeDiscovered, this, [this, previewLayout](QSize size) {
        const int width = qMax(100, list_->viewport()->width() - 24);
        if (mode_ == 2 && ImageDelegate::continuousHeight(width, size) != ImageDelegate::continuousHeight(width, {})
            && !previewLayout->isActive())
            previewLayout->start();
    });
    connect(previewLayout, &QTimer::timeout, this, [this] {
        if (mode_ == 2)
            list_->doItemsLayout();
    });
    connect(model_, &ImageListModel::previewSlotsAvailable, list_->viewport(), qOverload<>(&QWidget::update));
    canvas_=new ImageCanvas; stack_->addWidget(canvas_);
    list_->viewport()->installEventFilter(this);
    canvas_->viewport()->setAcceptDrops(true);
    canvas_->viewport()->installEventFilter(this);
#ifdef Q_OS_MACOS
    list_->viewport()->setMouseTracking(true);
    canvas_->viewport()->setMouseTracking(true);
    pinAction_ = view->addAction("置顶");
    pinAction_->setCheckable(true);
    connect(pinAction_, &QAction::toggled, this, [this] { updateWindowChrome(); });
    folderAction_ = file->addAction("打开所在文件夹", this, [this] {
        if (!catalog_.currentPath().isEmpty())
            QDesktopServices::openUrl(QUrl::fromLocalFile(catalog_.directory()));
    });
    statusTimer_ = new QTimer(this);
    statusTimer_->setSingleShot(true);
    connect(statusTimer_, &QTimer::timeout, this, [this] {
        transientStatus_.clear();
        updateWindowChrome();
    });
    zoomHintTimer_ = new QTimer(this);
    zoomHintTimer_->setSingleShot(true);
    connect(zoomHintTimer_, &QTimer::timeout, this, &MainWindow::updateWindowChrome);
    chromeTimer_ = new QTimer(this);
    chromeTimer_->setSingleShot(true);
    connect(chromeTimer_, &QTimer::timeout, this, &MainWindow::updateWindowChrome);
    connect(qApp, &QGuiApplication::applicationStateChanged, this, &MainWindow::scheduleWindowChrome);
    connect(canvas_, &ImageCanvas::infoRequested, this, [this](bool visible) {
        infoHeld_ = visible;
        if (visible)
            loadPhotoCard();
        updateWindowChrome();
    });
    connect(canvas_, &ImageCanvas::infoScrolled, this, [this](int distance) {
        MacWindowChrome::scrollInfo(*this, distance);
    });
    connect(canvas_, &ImageCanvas::wheelZoomed, this, [this](double scale, bool snapped, bool enlarged) {
        if (enlarged && mode_ == 1)
            growImageWindow(scale);
        zoomText_ = QString("%1%").arg(qRound(scale * 100));
        if (snapped) {
            zoomPulse_.restart();
            QTimer::singleShot(170, Qt::PreciseTimer, this, &MainWindow::updateWindowChrome);
        }
        zoomHintTimer_->start(720);
        updateWindowChrome();
    });
#else
    statusStrip_ = statusBar();
    status_ = new QLabel;
    statusStrip_->addWidget(status_, 1);
#endif
    if (modes_)
        connect(modes_, &QComboBox::currentIndexChanged, this, &MainWindow::setMode);
    connect(list_,&QListView::doubleClicked,this,[this](const QModelIndex &index){catalog_.select(index.row());setMode(1);});
    connect(list_->selectionModel(),&QItemSelectionModel::currentChanged,this,[this](const QModelIndex &index){if(index.isValid()){catalog_.select(index.row());updateStatus();}});
    connect(model_,&QAbstractItemModel::dataChanged,list_,[this]{if(mode_==2)list_->doItemsLayout();list_->viewport()->update();});
    connect(canvas_,&ImageCanvas::zoomChanged,this,&MainWindow::updateStatus);
#ifdef Q_OS_MACOS
    connect(canvas_, &ImageCanvas::openImageRequested, this, [this] {
        if (catalog_.current() < 0 || !canvas_->error().isEmpty())
            chooseImage();
    });
    connect(canvas_, &ImageCanvas::closeImageRequested, this, &MainWindow::close);
#endif
    QSettings settings; restoreGeometry(settings.value("windowGeometry").toByteArray());
#ifdef Q_OS_MACOS
    setWindowState(Qt::WindowNoState);
#endif
    setMode(0);
}
void MainWindow::chooseImage() { choose(false); }

void MainWindow::choose(bool folder) {
    if (fileDialog_)
        return;
    auto *dialog = new QFileDialog(this, folder ? "打开图片文件夹" : "打开文件", catalog_.directory());
    fileDialog_ = dialog;
    dialog->setAttribute(Qt::WA_DeleteOnClose);
    dialog->setFileMode(folder ? QFileDialog::Directory : QFileDialog::ExistingFile);
    if (folder)
        dialog->setOption(QFileDialog::ShowDirsOnly);
    connect(dialog, &QFileDialog::finished, this, [this, dialog](int result) {
        fileDialog_.clear();
        if (result != QDialog::Accepted || dialog->selectedFiles().isEmpty())
            return;
        show();
        raise();
        activateWindow();
        openPath(dialog->selectedFiles().first());
    });
    if (isVisible())
        dialog->open();
    else
        dialog->show(); // Cocoa needs a non-modal panel when there is no visible parent.
}

void MainWindow::clearImage() {
    ++catalogGeneration_;
    catalogScan_.cancel();
    catalogScanPending_ = false;
    ++loadGeneration_;
    decodeTask_.cancel();
    catalog_ = Catalog{};
    model_->setFiles({});
    loadedPath_.clear();
    currentSize_ = {};
#ifdef Q_OS_MACOS
    photoCard_ = {};
    photoPending_ = false;
    photoTask_.cancel();
    zoomHintTimer_->stop();
    zoomPulse_.invalidate();
#endif
    setWindowTitle("影见 PicSkim · 开发版");
    canvas_->showPlaceholder();
    setMode(0);
}
QMenu *MainWindow::addSettingsMenus(std::function<QDialog *()> makeDialog) {
    auto *help = menuBar()->addMenu("帮助");
    auto showSettings = [this, makeDialog = std::move(makeDialog)](bool showAbout) {
        if (!settingsDialog_)
            settingsDialog_ = makeDialog();
        if (showAbout) {
            auto *tabs = settingsDialog_->findChild<QTabWidget *>();
            tabs->setCurrentIndex(tabs->count() - 1);
        }
        settingsDialog_->show();
        settingsDialog_->raise();
        settingsDialog_->activateWindow();
    };
    auto *settings = help->addAction("设置…");
    settings->setShortcut(QKeySequence::Preferences);
    settings->setMenuRole(QAction::PreferencesRole);
    connect(settings, &QAction::triggered, this, [showSettings] { showSettings(false); });
    auto *about = help->addAction("关于影见 PicSkim");
    about->setMenuRole(QAction::AboutRole);
    connect(about, &QAction::triggered, this, [showSettings] { showSettings(true); });
    return help;
}
QDialog *MainWindow::createSettingsDialog(QWidget *associations, QWidget *updates) {
#ifdef Q_OS_MACOS
    auto *dialog = new GlassSettingsDialog(this);
#else
    auto *dialog = new QDialog(this);
#endif
    dialog->setWindowTitle("影见 PicSkim 设置");
    dialog->setAttribute(Qt::WA_DeleteOnClose);
    dialog->resize(500, 310);
    auto *layout = new QVBoxLayout(dialog);
    auto *tabs = new QTabWidget(dialog);
#ifdef Q_OS_MACOS
    tabs->setStyleSheet("QTabWidget::pane { background: transparent; border: 0; }");
    auto *general = new QWidget(tabs);
    auto *generalLayout = new QVBoxLayout(general);
    auto *keepRunning = new QCheckBox("关闭窗口后在 Dock 保持运行", general);
    keepRunning->setChecked(!QApplication::quitOnLastWindowClosed());
    connect(keepRunning, &QCheckBox::toggled, general, [](bool enabled) {
        QSettings().setValue(keepRunningInDockSetting, enabled);
        QApplication::setQuitOnLastWindowClosed(!enabled);
    });
    generalLayout->addWidget(keepRunning);
    auto *dockHint = new QLabel("开启后，点击 Dock 图标可重新打开窗口。按 ⌘Q 可彻底退出影见。", general);
    dockHint->setWordWrap(true);
    generalLayout->addWidget(dockHint);
    generalLayout->addStretch();
    tabs->addTab(general, "通用");
#endif
    if (associations)
        tabs->addTab(associations, "文件关联");
    if (updates)
        tabs->addTab(updates, "更新");

    auto *about = new QWidget(tabs);
    auto *aboutLayout = new QVBoxLayout(about);
    auto *title = new QLabel("影见 PicSkim", about);
    auto font = title->font();
    font.setPointSize(font.pointSize() + 4);
    font.setBold(true);
    title->setFont(font);
    aboutLayout->addWidget(title);
    aboutLayout->addWidget(new QLabel("当前版本 " + QCoreApplication::applicationVersion(), about));
    auto *link = new QLabel("<a href=\"https://github.com/wangwaing/PicSkim\">在 GitHub 查看影见 PicSkim</a>", about);
    link->setTextFormat(Qt::RichText);
    link->setTextInteractionFlags(Qt::TextBrowserInteraction);
    link->setOpenExternalLinks(true);
    aboutLayout->addWidget(link);
    aboutLayout->addStretch();
    tabs->addTab(about, "关于");
    layout->addWidget(tabs);

    auto *buttons = new QDialogButtonBox(QDialogButtonBox::Close, dialog);
    connect(buttons, &QDialogButtonBox::rejected, dialog, &QDialog::reject);
    layout->addWidget(buttons);
    return dialog;
}
bool MainWindow::openPath(const QString &path) {
    if (fileDialog_)
        fileDialog_->reject();
    if (!catalog_.prepare(path)) {
        QMessageBox::warning(this, "无法打开", catalog_.error());
        return false;
    }
    ++catalogGeneration_;
    catalogScan_.cancel();
    catalogScanPending_ = true;
    ++loadGeneration_; decodeTask_.cancel(); loadedPath_.clear(); currentSize_={};
    model_->setFiles(catalog_.files());
    setWindowTitle(QString("%1 — 影见 PicSkim · 开发版").arg(QFileInfo(catalog_.directory()).fileName()));
    const bool folder = catalog_.files().isEmpty();
    if (folder)
        canvas_->setMessage("正在读取文件夹…");
    setMode(folder ? 0 : 1);
    return true;
}
void MainWindow::startCatalogScan() {
    if (!catalogScanPending_)
        return;
    catalogScanPending_ = false;
    const auto generation = catalogGeneration_;
    auto *watcher = new QFutureWatcher<QStringList>(this);
    connect(watcher, &QFutureWatcher<QStringList>::finished, this, [this, watcher, generation] {
        watcher->deleteLater();
        if (generation != catalogGeneration_ || watcher->isCanceled())
            return;
        catalog_.applyScan(watcher->result());
        model_->setFiles(catalog_.files());
        list_->setCurrentIndex(model_->index(catalog_.current()));
        if (catalog_.files().isEmpty())
            canvas_->setMessage("这个文件夹里没有可显示的图片\n\n试试打开另一个文件夹");
        if (mode_ != 1)
            setMode(mode_);
        else if (!canvas_->hasImage() && canvas_->error().isEmpty())
            setMode(1);
        else
            updateStatus();
    });
    catalogScan_ = QtConcurrent::run(&catalogPool_, [catalog = catalog_](QPromise<QStringList> &promise) {
        const auto files = catalog.scan([&promise] { return promise.isCanceled(); });
        if (!promise.isCanceled())
            promise.addResult(files);
    });
    watcher->setFuture(catalogScan_);
}
void MainWindow::setMode(int mode) {
    if(mode<0 || mode>2) return;
    if (mode != 1 && mode_ == 1) {
        ++loadGeneration_;
        decodeTask_.cancel();
#ifdef Q_OS_MACOS
        photoPending_ = false;
        photoTask_.cancel();
#endif
    }
    mode_ = mode;
    if (modes_) {
        const QSignalBlocker blocker(modes_);
        modes_->setCurrentIndex(mode);
    }
#ifdef Q_OS_MACOS
    modeActions_[mode]->setChecked(true);
#endif
    if (catalog_.files().isEmpty()) {
        stack_->setCurrentWidget(canvas_);
    } else if(mode==1) {stack_->setCurrentWidget(canvas_); showCurrent();}
    else {
        model_->setPreviewSize(mode==2?1600:384);
        if(catalog_.current()>=0)list_->setCurrentIndex(model_->index(catalog_.current()));
        delegate_->continuous=mode==2;
        list_->setViewMode(mode==0?QListView::IconMode:QListView::ListMode);
        list_->setFlow(mode==0?QListView::LeftToRight:QListView::TopToBottom);
        list_->setWrapping(mode==0); list_->setMovement(QListView::Static); list_->setGridSize({});
        // QListView's movement mode can reset the viewport's drop handling.
        list_->viewport()->setAcceptDrops(true);
        stack_->setCurrentWidget(list_); list_->doItemsLayout();
        if(catalog_.current()>=0) list_->scrollTo(model_->index(catalog_.current()));
    }
    if (mode_ != 1)
        startCatalogScan();
    updateStatus();
}
void MainWindow::showCurrent() {
    const QString path=catalog_.currentPath(); if(path.isEmpty()) return;
    if(path==loadedPath_ && canvas_->hasImage())return;
    ++loadGeneration_; const int generation=loadGeneration_; decodeTask_.cancel(); currentSize_={};
    canvas_->setMessage("正在读取图片…");
#ifdef Q_OS_MACOS
    zoomHintTimer_->stop();
    zoomPulse_.invalidate();
    photoCard_ = {};
    photoPending_ = false;
    photoTask_.cancel();
#endif
    struct Result {
        QImage image;
        QString error;
    };
    auto *watcher=new QFutureWatcher<Result>(this);
    connect(watcher,&QFutureWatcher<Result>::finished,this,[this,watcher,generation,path]{
        if(watcher->isCanceled()) { watcher->deleteLater(); return; }
        auto result=watcher->result(); watcher->deleteLater();
        if (generation != loadGeneration_ || mode_ != 1)
            return;
        if(result.image.isNull())canvas_->setMessage(result.error,true);
        else {
            currentSize_ = result.image.size();
            loadedPath_ = path;
            canvas_->setImage(result.image);
#ifdef Q_OS_MACOS
            placeImageWindow(currentSize_);
            if (QFileInfo(path).suffix().compare("gif", Qt::CaseInsensitive) == 0)
                canvas_->playGif(path);
#endif
            qCDebug(imageOpenLog) << "Displayed" << QFileInfo(path).suffix() << currentSize_;
        }
        updateStatus();
        startCatalogScan();
    });
    const auto task = QtConcurrent::run(&decodePool_, [path] {
        Result result;
        result.image = readImage(path, &result.error);
        return result;
    });
    decodeTask_ = task;
    watcher->setFuture(task);
}
#ifdef Q_OS_MACOS
void MainWindow::loadPhotoCard() {
    if (!canvas_->hasImage() || photoPending_ || !photoCard_.filename.isEmpty())
        return;
    photoPending_ = true;
    const int generation = loadGeneration_;
    auto *watcher = new QFutureWatcher<MacWindowChrome::PhotoCard>(this);
    connect(watcher, &QFutureWatcher<MacWindowChrome::PhotoCard>::finished, this, [this, watcher, generation] {
        watcher->deleteLater();
        if (generation != loadGeneration_)
            return;
        photoPending_ = false;
        if (!watcher->isCanceled()) {
            photoCard_ = watcher->result();
            updateWindowChrome();
        }
    });
    const auto task = QtConcurrent::run(&photoPool_, [path = loadedPath_, image = canvas_->image()] {
        MacWindowChrome::PhotoCard photo;
        const QFileInfo file(path);
        photo.filename = file.fileName();
        photo.folderPath = file.absolutePath();
        const QSize thumbnailSize = image.size().scaled(144,144,Qt::KeepAspectRatio).expandedTo(QSize(1,1));
        photo.thumbnail = image.scaled(thumbnailSize, Qt::IgnoreAspectRatio, Qt::SmoothTransformation);
        photo.metadata = readMacImageMetadata(path);
        photo.file.append({"文件大小", QLocale().formattedDataSize(file.size())});
        if (file.birthTime().isValid())
            photo.file.append({"创建日期", file.birthTime().toLocalTime().toString("yyyy-MM-dd HH:mm")});
        photo.file.append({"像素尺寸", QString("%1 × %2").arg(image.width()).arg(image.height())});
        const auto profile = photo.metadata.profile.isEmpty() ? image.colorSpace().description() : photo.metadata.profile;
        if (!profile.isEmpty())
            photo.file.append({"色彩配置", profile});
        return photo;
    });
    photoTask_ = task;
    watcher->setFuture(task);
}
#endif
void MainWindow::step(int delta) {catalog_.step(delta);if(catalog_.current()<0)return;list_->setCurrentIndex(model_->index(catalog_.current()));if(mode_==1)showCurrent();else list_->scrollTo(model_->index(catalog_.current()));updateStatus();}
void MainWindow::updateStatus() {
    const bool has=catalog_.current()>=0;
#ifdef Q_OS_MACOS
    const bool canStep = has && catalog_.files().size() > 1;
    previous_->setEnabled(canStep);
    next_->setEnabled(canStep);
#else
    previous_->setEnabled(has && catalog_.current()>0);next_->setEnabled(has && catalog_.current()<catalog_.files().size()-1);
#endif
    for(auto *action:{zoomIn_,zoomOut_,fit_,actual_,rotate_})action->setEnabled(mode_==1 && canvas_->hasImage());
    QString text;
    if (has) {
        text = QString("%1 / %2    %3").arg(catalog_.current()+1).arg(catalog_.files().size()).arg(QFileInfo(catalog_.currentPath()).fileName());
        if (mode_ == 1 && currentSize_.isValid())
            text += QString("    %1 × %2    %3%").arg(currentSize_.width()).arg(currentSize_.height()).arg(qRound(canvas_->zoom()*100));
    } else {
        text = QString("影见 PicSkim %1 · 打开图片或文件夹开始浏览").arg(QCoreApplication::applicationVersion());
    }
#ifdef Q_OS_MACOS
    statusText_ = text;
    folderAction_->setEnabled(has);
    scheduleWindowChrome();
#else
    status_->setText(text);
#endif
}
void MainWindow::showStatusMessage(const QString &message, int timeout) {
#ifdef Q_OS_MACOS
    transientStatus_ = message;
    statusTimer_->start(timeout);
    updateWindowChrome();
#else
    statusStrip_->showMessage(message, timeout);
#endif
}

#ifdef Q_OS_MACOS
bool MainWindow::event(QEvent *event) {
    switch (event->type()) {
    case QEvent::Move:
    case QEvent::Resize:
    case QEvent::WindowStateChange:
    case QEvent::WindowActivate:
    case QEvent::WindowDeactivate:
        scheduleWindowChrome();
        break;
    default:
        break;
    }
    return QMainWindow::event(event);
}

void MainWindow::scheduleWindowChrome() {
    if (chromeTimer_ && isVisible() && !chromeTimer_->isActive())
        chromeTimer_->start();
}

void MainWindow::showEvent(QShowEvent *event) {
    QMainWindow::showEvent(event);
    MacWindowChrome::showBackdrop(*this);
    MacWindowChrome::trackPointer(*this, [window = QPointer<MainWindow>(this)] {
        if (window)
            window->scheduleWindowChrome();
    });
    if (!isMaximized() && !isFullScreen() && screen())
        move(screen()->availableGeometry().center() - QPoint(frameGeometry().width() / 2, frameGeometry().height() / 2));
    scheduleWindowChrome();
}

void MainWindow::hideEvent(QHideEvent *event) {
    chromeTimer_->stop();
    MacWindowChrome::hideInfo(*this);
    QMainWindow::hideEvent(event);
}

void MainWindow::updateWindowChrome() {
    if (!isVisible() || isMinimized())
        return;
    const QRect area = stack_->rect();
    const QPoint cursor = stack_->mapFromGlobal(QCursor::pos());
    const bool hovering = area.contains(cursor);
    const int titleHeight = MacWindowChrome::titleBarHeight(*this);
    const QPoint origin = stack_->mapTo(this, QPoint());
    MacWindowChrome::Overlays overlays;
    constexpr int statusHeight = 34;
    constexpr int arrowSize = 36;
    constexpr int pinSize = 34;
    const QRect pinRect(area.width() - pinSize - 8, 0, pinSize, pinSize);
    const QRect pinHover(pinRect.left() - 8, 0, pinSize + 16, pinRect.bottom() + 9);
    const bool showPin = pinAction_->isChecked() || (hovering && pinHover.contains(cursor));
    if (!isFullScreen() && hovering && cursor.y() < titleHeight) {
        const int titleWidth = showPin ? pinRect.left() - 4 : area.width();
        overlays.title = QRect(0, 0, titleWidth, titleHeight).translated(origin);
    }
    if (hovering && cursor.y() >= area.height() - statusHeight - 8) {
        overlays.status = QRect(5, area.height() - statusHeight - 4, area.width() - 10, statusHeight).translated(origin);
        overlays.statusText = transientStatus_.isEmpty() ? statusText_ : transientStatus_;
        if (!catalog_.currentPath().isEmpty()) {
            overlays.folderPath = catalog_.directory();
            overlays.folderName = QFileInfo(overlays.folderPath).fileName();
            if (overlays.folderName.isEmpty())
                overlays.folderName = overlays.folderPath;
        }
    }
    if (showPin)
        overlays.pin = pinRect.translated(origin);
    if (hovering && mode_ == 1 && canvas_->hasImage() && !infoHeld_) {
        if (cursor.x() < arrowSize + 14)
            overlays.previous = QRect(7, (area.height() - arrowSize) / 2, arrowSize, arrowSize).translated(origin);
        if (cursor.x() >= area.width() - arrowSize - 14)
            overlays.next = QRect(area.width() - arrowSize - 7, (area.height() - arrowSize) / 2, arrowSize, arrowSize).translated(origin);
    }
    if (mode_ == 1 && canvas_->hasImage()) {
        if (infoHeld_) {
            if (!photoCard_.filename.isEmpty())
                overlays.photo = &photoCard_;
        } else if (zoomHintTimer_->isActive()) {
            constexpr int width = 106;
            constexpr int height = 42;
            const int bottom = overlays.status.isEmpty() ? 6 : statusHeight + 8;
            overlays.zoom = QRect((area.width() - width) / 2, area.height() - height - bottom, width, height).translated(origin);
            overlays.zoomText = zoomText_;
            overlays.zoomEmphasized = zoomPulse_.isValid() && zoomPulse_.elapsed() < 170;
        }
    }
    MacWindowChrome::update(*this, overlays, {pinAction_, previous_, next_, folderAction_});
}

void MainWindow::placeImageWindow(const QSize &imageSize) {
    if (!screen())
        return;
    if (isFullScreen()) {
        canvas_->fit();
        return;
    }
    if (isMaximized())
        showNormal();
    const QRect available = screen()->availableGeometry();
    const QSize frameExtra = frameGeometry().size() - size();
    const QSize screenArea = (available.size() - frameExtra).expandedTo(QSize(1, 1));
    const bool oversized = imageSize.width() > screenArea.width() || imageSize.height() > screenArea.height();
    const QSize imageWindow = oversized ? imageSize.scaled(screenArea, Qt::KeepAspectRatio) : imageSize;
    resize(imageWindow.expandedTo(QSize(215, 150)).boundedTo(screenArea));
    move(available.center() - QPoint(frameGeometry().width() / 2, frameGeometry().height() / 2));
    if (oversized)
        canvas_->fit();
    else
        canvas_->actualSize();
}

void MainWindow::growImageWindow(double scale) {
    if (!screen() || isFullScreen() || isMaximized())
        return;
    QSize image = canvas_->image().size();
    if (canvas_->rotation() % 180)
        image.transpose();
    if (image.isEmpty())
        return;
    const QRect available = screen()->availableGeometry();
    const QSize frameExtra = frameGeometry().size() - size();
    const QSize limit = (available.size() - frameExtra).expandedTo(QSize(1, 1));
    const double allowed = qMin(double(limit.width()) / image.width(), double(limit.height()) / image.height());
    const QSize desired = (QSizeF(image) * qMin(scale, allowed)).toSize().boundedTo(limit);
    const QSize grown = desired.expandedTo(size());
    if (grown == size() || grown.width() > limit.width() || grown.height() > limit.height())
        return;
    resize(grown);
    const QRect frame = frameGeometry();
    const QPoint origin(qBound(available.left(), frame.left(), available.right() - frame.width() + 1),
                        qBound(available.top(), frame.top(), available.bottom() - frame.height() + 1));
    if (origin != frame.topLeft())
        move(pos() + origin - frame.topLeft());
}
#endif
bool MainWindow::handleFileDrag(QDropEvent *event) {
    if (event->possibleActions().testFlag(Qt::CopyAction)) {
        for (const auto &url : event->mimeData()->urls()) {
            const QString path = url.toLocalFile();
            if (path.isEmpty() || !Catalog::canOpen(path))
                continue;
            // Opening an image never moves the source file.
            event->setDropAction(Qt::CopyAction);
            event->accept();
            if (event->type() == QEvent::Drop)
                openPath(path);
            return true;
        }
    }
    event->ignore();
    return false;
}

bool MainWindow::eventFilter(QObject *watched, QEvent *event) {
    switch (event->type()) {
#ifdef Q_OS_MACOS
    case QEvent::Enter:
    case QEvent::Leave:
    case QEvent::MouseMove:
        scheduleWindowChrome();
        break;
#endif
    case QEvent::DragEnter:
    case QEvent::DragMove:
    case QEvent::Drop:
        if (handleFileDrag(static_cast<QDropEvent *>(event)))
            return true;
        break;
    default:
        break;
    }
    return QMainWindow::eventFilter(watched, event);
}

void MainWindow::dragEnterEvent(QDragEnterEvent *event) { handleFileDrag(event); }
void MainWindow::dragMoveEvent(QDragMoveEvent *event) { handleFileDrag(event); }
void MainWindow::dropEvent(QDropEvent *event) { handleFileDrag(event); }
void MainWindow::closeEvent(QCloseEvent *event) {
    QMainWindow::closeEvent(event);
    if (!event->isAccepted())
        return;
    QSettings().setValue("windowGeometry", saveGeometry());
    if (fileDialog_)
        fileDialog_->reject();
    clearImage();
}
