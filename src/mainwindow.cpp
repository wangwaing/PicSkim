#include "mainwindow.h"
#include "imagecanvas.h"
#include "imagelistmodel.h"
#include <QLoggingCategory>
#include <QtWidgets>
#include <QtConcurrent>
#ifdef Q_OS_MACOS
#include "macwindowchrome.h"
#endif
Q_LOGGING_CATEGORY(imageOpenLog, "picskim.imageopen", QtWarningMsg)
MainWindow::MainWindow(QWidget *parent) : QMainWindow(parent) {
    setWindowTitle("影见 PicSkim · 开发版"); resize(1100,760); setAcceptDrops(true); decodePool_.setMaxThreadCount(1);
#ifdef Q_OS_MACOS
#if QT_VERSION >= QT_VERSION_CHECK(6, 9, 0)
    setWindowFlag(Qt::ExpandedClientAreaHint);
    setWindowFlag(Qt::NoTitleBarBackgroundHint);
#endif
    setAttribute(Qt::WA_ContentsMarginsRespectsSafeArea, false);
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
    list_->setStyleSheet("QListView {background:#17191d; border:0; padding:8px;}");
    delegate_=new ImageDelegate(model_,list_); list_->setItemDelegate(delegate_); stack_->addWidget(list_);
    canvas_=new ImageCanvas; stack_->addWidget(canvas_);
    list_->viewport()->installEventFilter(this);
    canvas_->viewport()->setAcceptDrops(true);
    canvas_->viewport()->installEventFilter(this);
#ifdef Q_OS_MACOS
    statusStrip_ = new QStatusBar(stack_);
    statusStrip_->setSizeGripEnabled(false);
    statusStrip_->setStyleSheet("QStatusBar { background: #25282d; color: #f2f2f2; }"
                                "QStatusBar QLabel { color: #f2f2f2; padding-left: 8px; }");
    statusStrip_->hide();
    pinButton_ = new QToolButton(stack_);
    pinButton_->setFocusPolicy(Qt::NoFocus);
    auto *pin = view->addAction("置顶");
    pin->setCheckable(true);
    pin->setToolTip("切换窗口置顶");
    pinButton_->setDefaultAction(pin);
    pinButton_->setStyleSheet("QToolButton { background: #292c31; color: white; border: 1px solid #585c64;"
                              " border-radius: 6px; padding: 3px 9px; }"
                              "QToolButton:checked { background: #285a9e; border-color: #82b0f1; }");
    pinButton_->hide();
    connect(pin, &QAction::toggled, this, [this] { updateWindowChrome(); });
    chromeTimer_ = new QTimer(this);
    chromeTimer_->setInterval(40);
    connect(chromeTimer_, &QTimer::timeout, this, &MainWindow::updateWindowChrome);
    connect(stack_, &QStackedWidget::currentChanged, this, [this] {
        statusStrip_->raise();
        pinButton_->raise();
    });
#else
    statusStrip_ = statusBar();
#endif
    status_ = new QLabel;
    statusStrip_->addWidget(status_, 1);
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
    ++loadGeneration_;
    decodePool_.clear();
    catalog_ = Catalog{};
    model_->setFiles({});
    loadedPath_.clear();
    currentSize_ = {};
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
    auto *dialog = new QDialog(this);
    dialog->setWindowTitle("影见 PicSkim 设置");
    dialog->setAttribute(Qt::WA_DeleteOnClose);
    dialog->resize(500, 310);
    auto *layout = new QVBoxLayout(dialog);
    auto *tabs = new QTabWidget(dialog);
#ifdef Q_OS_MACOS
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
    if(!catalog_.open(path)) { QMessageBox::warning(this,"无法打开",catalog_.error()); return false; }
    ++loadGeneration_; decodePool_.clear(); loadedPath_.clear(); currentSize_={};
    model_->setFiles(catalog_.files());
    if(catalog_.current()>=0) list_->setCurrentIndex(model_->index(catalog_.current()));
    setWindowTitle(QString("%1 — 影见 PicSkim · 开发版").arg(QFileInfo(catalog_.directory()).fileName()));
    setMode(QFileInfo(path).isDir()?0:1);
    if(catalog_.files().isEmpty()) {canvas_->setMessage("这个文件夹里没有可显示的图片\n\n试试打开另一个文件夹");stack_->setCurrentWidget(canvas_);}
    updateStatus();return true;
}
void MainWindow::setMode(int mode) {
    if(mode<0 || mode>2) return;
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
    updateStatus();
}
void MainWindow::showCurrent() {
    const QString path=catalog_.currentPath(); if(path.isEmpty()) return;
    if(path==loadedPath_ && canvas_->hasImage())return;
    ++loadGeneration_; const int generation=loadGeneration_; decodePool_.clear(); currentSize_={};
    canvas_->setMessage("正在读取图片…");
    using Result=QPair<QImage,QString>;
    auto *watcher=new QFutureWatcher<Result>(this);
    connect(watcher,&QFutureWatcher<Result>::finished,this,[this,watcher,generation,path]{
        if(watcher->isCanceled()) { watcher->deleteLater(); return; }
        const auto result=watcher->result(); watcher->deleteLater(); if(generation!=loadGeneration_)return;
        if(result.first.isNull())canvas_->setMessage(result.second,true);
        else {
            currentSize_ = result.first.size();
            loadedPath_ = path;
            canvas_->setImage(result.first);
            qCDebug(imageOpenLog) << "Displayed" << QFileInfo(path).suffix() << currentSize_;
        }
        updateStatus();
    });
    watcher->setFuture(QtConcurrent::run(&decodePool_,[path]{QString error;QImage image=readImage(path,&error);return Result(image,error);}));
}
void MainWindow::step(int delta) {catalog_.step(delta);if(catalog_.current()<0)return;list_->setCurrentIndex(model_->index(catalog_.current()));if(mode_==1)showCurrent();else list_->scrollTo(model_->index(catalog_.current()));updateStatus();}
void MainWindow::updateStatus() {
    const bool has=catalog_.current()>=0;
    previous_->setEnabled(has && catalog_.current()>0);next_->setEnabled(has && catalog_.current()<catalog_.files().size()-1);
    for(auto *action:{zoomIn_,zoomOut_,fit_,actual_,rotate_})action->setEnabled(mode_==1 && canvas_->hasImage());
    if(!has) {status_->setText(QString("影见 PicSkim %1 · 打开图片或文件夹开始浏览").arg(QCoreApplication::applicationVersion()));return;}
    QString text=QString("%1 / %2    %3").arg(catalog_.current()+1).arg(catalog_.files().size()).arg(QFileInfo(catalog_.currentPath()).fileName());
    if(mode_==1 && currentSize_.isValid())text+=QString("    %1 × %2    %3%").arg(currentSize_.width()).arg(currentSize_.height()).arg(qRound(canvas_->zoom()*100));
    status_->setText(text);
}
void MainWindow::showStatusMessage(const QString &message, int timeout) {
    statusStrip_->showMessage(message, timeout);
}

#ifdef Q_OS_MACOS
void MainWindow::showEvent(QShowEvent *event) {
    QMainWindow::showEvent(event);
    updateWindowChrome();
    chromeTimer_->start();
}

void MainWindow::hideEvent(QHideEvent *event) {
    chromeTimer_->stop();
    QMainWindow::hideEvent(event);
}

void MainWindow::updateWindowChrome() {
    if (!isVisible() || isMinimized())
        return;
    const QRect area = stack_->rect();
    const QPoint cursor = stack_->mapFromGlobal(QCursor::pos());
    const bool hovering = area.contains(cursor);
    const int titleHeight = MacWindowChrome::titleBarHeight(*this);
    const int statusHeight = statusStrip_->sizeHint().height();
    const QSize pinSize = pinButton_->sizeHint();
    const int pinY = isFullScreen() ? 6 : titleHeight + 4;
    const QRect pinRect(area.width() - pinSize.width() - 8, pinY, pinSize.width(), pinSize.height());
    const QRect pinHover(pinRect.left() - 8, 0, pinSize.width() + 16, pinRect.bottom() + 8);
    const bool pinVisible = pinButton_->isChecked() || (hovering && pinHover.contains(cursor));
    const bool statusVisible = hovering && cursor.y() >= area.height() - statusHeight;
    const bool titleVisible = hovering && cursor.y() < titleHeight;

    MacWindowChrome::update(*this, titleVisible, pinButton_->isChecked());
    statusStrip_->setGeometry(0, area.height() - statusHeight, area.width(), statusHeight);
    if (statusVisible && statusStrip_->isHidden())
        statusStrip_->raise();
    statusStrip_->setVisible(statusVisible);
    pinButton_->setGeometry(pinRect);
    if (pinVisible && pinButton_->isHidden())
        pinButton_->raise();
    pinButton_->setVisible(pinVisible);
}
#endif
bool MainWindow::handleFileDrag(QDropEvent *event) {
    if (event->possibleActions().testFlag(Qt::CopyAction)) {
        for (const auto &url : event->mimeData()->urls()) {
            const QString path = url.toLocalFile();
            if (path.isEmpty())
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
