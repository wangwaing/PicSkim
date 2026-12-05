#include <QtTest>
#include <QTemporaryDir>
#include <QImage>
#include <QFile>
#include <QListView>
#include <QStackedWidget>
#include <QFileInfo>
#include <QFileDialog>
#include <QGraphicsItem>
#include <QLabel>
#include <QDialog>
#include <QTabWidget>
#include <QDragEnterEvent>
#include <QMimeData>
#include <QMouseEvent>
#include <QScrollBar>
#include <QMovie>
#include <QWheelEvent>
#include <QToolBar>
#include <QMenuBar>
#include <QMenu>
#include <QScreen>
#include <algorithm>
#include "imagelistmodel.h"
#include "catalog.h"
#include "imagecanvas.h"
#include "mainwindow.h"
class ViewerTests : public QObject {
    Q_OBJECT
private slots:
#ifdef Q_OS_MACOS
    void wheelPausesAtTenPointStepsAndContinues() {
        ImageCanvas canvas;
        canvas.resize(410, 310);
        QImage image(240, 180, QImage::Format_RGB32);
        image.fill(Qt::green);
        canvas.setImage(image);
        canvas.show();
        auto *viewport = canvas.viewport();
        const auto center = viewport->rect().center();
        auto scroll = [&](int angle) {
            QWheelEvent wheel(center, viewport->mapToGlobal(center), {}, {0, angle}, Qt::NoButton, Qt::NoModifier,
                              Qt::NoScrollPhase, false);
            QApplication::sendEvent(viewport, &wheel);
        };
        QSignalSpy feedback(&canvas, &ImageCanvas::wheelZoomed);
        scroll(120);
        QCOMPARE(qRound(canvas.zoom() * 100), 110);
        QCOMPARE(feedback.size(), 1);
        QVERIFY(feedback.first().at(1).toBool());
        scroll(12);
        QCOMPARE(qRound(canvas.zoom() * 100), 110);
        QTest::qWait(145);
        scroll(12);
        QVERIFY(canvas.zoom() > 1.1 && canvas.zoom() < 1.2);
        QVERIFY(!feedback.last().at(1).toBool());
        scroll(-60);
        QCOMPARE(qRound(canvas.zoom() * 100), 110);
        QVERIFY(feedback.last().at(1).toBool());
    }

    void oversizedImageFitsWithoutMaximizing() {
        MainWindow window;
        window.show();
        const auto available = window.screen()->availableGeometry();
        QTemporaryDir fixture;
        QVERIFY(fixture.isValid());
        const QSize pixels(available.width() + 240, available.height() + 80);
        QImage image(pixels, QImage::Format_RGB32);
        image.fill(Qt::green);
        const QString path = fixture.filePath("large.png");
        QVERIFY(image.save(path));
        QVERIFY(window.openPath(path));
        QTRY_VERIFY(window.canvas()->hasImage());
        QVERIFY(!window.isMaximized());
        QVERIFY(!window.isFullScreen());
        const auto viewport = window.canvas()->viewport()->size();
        QVERIFY(window.canvas()->zoom() < 1);
        QVERIFY(window.canvas()->zoom() * pixels.width() <= viewport.width());
        QVERIFY(window.canvas()->zoom() * pixels.height() <= viewport.height());
        QVERIFY(window.width() <= available.width());
        QVERIFY(window.height() <= available.height());
    }

    void longPressAndWheelAreIndependentOfWindowDrag() {
        ImageCanvas canvas;
        canvas.resize(320, 240);
        QImage image(160, 100, QImage::Format_RGB32);
        image.fill(Qt::green);
        canvas.setImage(image);
        canvas.show();
        auto *viewport = canvas.viewport();
        const QPoint center = viewport->rect().center();
        auto scroll = [&](int angle) {
            QWheelEvent wheel(center, viewport->mapToGlobal(center), {}, {0, angle}, Qt::NoButton, Qt::NoModifier,
                              Qt::NoScrollPhase, false);
            QApplication::sendEvent(viewport, &wheel);
        };
        const double initial = canvas.zoom();
        scroll(24);
        QVERIFY(canvas.zoom() > initial && canvas.zoom() < initial * 1.2);
        scroll(-24);
        QVERIFY(qAbs(canvas.zoom() - initial) < .001);
        QSignalSpy info(&canvas, &ImageCanvas::infoRequested);
        QSignalSpy scrolled(&canvas, &ImageCanvas::infoScrolled);
        QTest::mousePress(viewport, Qt::LeftButton, Qt::NoModifier, center);
        QTRY_COMPARE(info.size(), 1);
        QCOMPARE(info.first().at(0).toBool(), true);
        scroll(-24);
        QCOMPARE(scrolled.size(), 1);
        QVERIFY(qAbs(canvas.zoom() - initial) < .001);
        QTest::mouseRelease(viewport, Qt::LeftButton, Qt::NoModifier, center);
        QCOMPARE(info.size(), 2);
        QCOMPARE(info.last().at(0).toBool(), false);
    }

    void animatedGifPlaysAndClearsWhenSwitchingPhotos() {
        QTemporaryDir fixture;
        QFile gif(fixture.filePath("motion.gif"));
        QVERIFY(gif.open(QIODevice::WriteOnly));
        // A looping 2x2 GIF with a red frame and a green frame.
        const auto bytes = QByteArray::fromBase64(
            "R0lGODlhAgACAIAAAPAAAACqACH/C05FVFNDQVBFMi4wAwEAAAAh+QQACgAAACwAAAAAAgACAAACBARBEAUAIfkEAAoAAAAsAAAAAAIAAgAAAgQMwzAFADs=");
        QCOMPARE(gif.write(bytes), bytes.size());
        gif.close();
        MainWindow window;
        window.show();
        QVERIFY(window.openPath(gif.fileName()));
        QTRY_VERIFY(window.canvas()->hasImage());
        auto *movie = window.canvas()->findChild<QMovie *>();
        QVERIFY(movie);
        QSignalSpy frames(movie, &QMovie::frameChanged);
        QTRY_VERIFY(frames.size() >= 2);
        QVERIFY(frames.first().at(0).toInt() != frames.at(1).at(0).toInt());
        window.close();
        QCOMPARE(movie->state(), QMovie::NotRunning);
        QVERIFY(movie->fileName().isEmpty());
    }

    void macBrowsingModesRemainAvailableWithoutToolbar() {
        MainWindow window;
        QVERIFY(window.findChildren<QToolBar *>().isEmpty());
        const auto menus = window.menuBar()->findChildren<QMenu *>();
        const auto modeMenu = std::find_if(menus.begin(), menus.end(), [](QMenu *menu) {
            return menu->title() == "浏览模式";
        });
        QVERIFY(modeMenu != menus.end());
        const auto actions = (*modeMenu)->actions();
        QCOMPARE(actions.size(), 3);
        for (int mode : {1, 2, 0}) {
            actions.at(mode)->trigger();
            QCOMPARE(window.mode(), mode);
            QVERIFY(actions.at(mode)->isChecked());
        }
        const auto actionsForWindow = window.findChildren<QAction *>();
        const auto item = std::find_if(actionsForWindow.begin(), actionsForWindow.end(), [](QAction *action) {
            return action->text() == "置顶";
        });
        QVERIFY(item != actionsForWindow.end());
        const auto *pin = *item;
        QVERIFY(pin);
        QVERIFY(pin->isCheckable());
        QVERIFY(!pin->isChecked());
    }
#endif
    void settingsKeepsAboutLastAndShowsRunningVersion() {
        const auto originalVersion = QCoreApplication::applicationVersion();
        QCoreApplication::setApplicationVersion("0.4.0");
        MainWindow window;
        const std::unique_ptr<QDialog> dialog(window.createSettingsDialog(new QWidget, new QWidget));
        QCoreApplication::setApplicationVersion(originalVersion);
        bool hasVersion = false, hasProjectLink = false;
        auto *tabs = dialog->findChild<QTabWidget *>();
        QVERIFY(tabs);
        QCOMPARE(tabs->tabText(tabs->count() - 1), QString("关于"));
        for (const auto *label : tabs->widget(tabs->count() - 1)->findChildren<QLabel *>()) {
            hasVersion |= label->text().contains("0.4.0");
            hasProjectLink |= label->openExternalLinks() &&
                label->text().contains("https://github.com/wangwaing/PicSkim");
        }
        QVERIFY(hasVersion);
        QVERIFY(hasProjectLink);
    }
    void dropsImageInEveryView_data() {
        QTest::addColumn<int>("mode");
        QTest::addColumn<bool>("outerWindow");
        QTest::newRow("outer window") << -1 << true;
        QTest::newRow("empty canvas") << -1 << false;
        QTest::newRow("single image") << 1 << false;
        QTest::newRow("thumbnails") << 0 << false;
        QTest::newRow("continuous") << 2 << false;
    }
    void dropsImageInEveryView() {
        QFETCH(int, mode);
        QFETCH(bool, outerWindow);
        QTemporaryDir fixture;
        QVERIFY(fixture.isValid());
        const auto first = fixture.filePath("1.png");
        const auto dropped = fixture.filePath("2.png");
        QImage original(40, 20, QImage::Format_RGB32);
        original.fill(Qt::red);
        QVERIFY(original.save(first));
        QImage replacement(81, 39, QImage::Format_RGB32);
        replacement.fill(Qt::green);
        QVERIFY(replacement.save(dropped));

        MainWindow window;
        window.show();
        if (mode >= 0) {
            QVERIFY(window.openPath(first));
            window.setMode(mode);
        }
        QWidget *target = &window;
        if (!outerWindow) {
            auto *stack = qobject_cast<QStackedWidget *>(window.centralWidget());
            QVERIFY(stack);
            auto *view = qobject_cast<QAbstractScrollArea *>(stack->currentWidget());
            QVERIFY(view);
            target = view->viewport();
        }
        QVERIFY(target->acceptDrops());
        QMimeData mime;
        QFile notes(fixture.filePath("notes.txt"));
        QVERIFY(notes.open(QIODevice::WriteOnly));
        notes.close();
        mime.setUrls({QUrl::fromLocalFile(notes.fileName()), QUrl::fromLocalFile(dropped)});
        const QPoint position(20, 20);
        QDragEnterEvent enter(position, Qt::CopyAction | Qt::MoveAction, &mime, Qt::LeftButton, Qt::NoModifier);
        QApplication::sendEvent(target, &enter);
        QVERIFY(enter.isAccepted());
        QDragMoveEvent move(position, Qt::CopyAction | Qt::MoveAction, &mime, Qt::LeftButton, Qt::NoModifier);
        QApplication::sendEvent(target, &move);
        QVERIFY(move.isAccepted());
        QDropEvent drop(position, Qt::CopyAction | Qt::MoveAction, &mime, Qt::LeftButton, Qt::NoModifier);
        QApplication::sendEvent(target, &drop);
        QVERIFY(drop.isAccepted());
        QCOMPARE(drop.dropAction(), Qt::CopyAction);
        QCOMPARE(window.mode(), 1);
        QTRY_VERIFY(window.canvas()->hasImage());
        QCOMPARE(window.canvas()->scene()->items().first()->boundingRect().size(), QSizeF(81, 39));
    }
    void opensJpeAndSvg() {
        QTemporaryDir fixture;
        QVERIFY(fixture.isValid());
        const QString jpeg = fixture.filePath(".照片.jpe");
        QImage raster(64, 32, QImage::Format_RGB32);
        raster.fill(Qt::green);
        QVERIFY(raster.save(jpeg, "JPEG"));
        Catalog catalog;
        QVERIFY(catalog.open(jpeg));
        QCOMPARE(catalog.currentPath(), jpeg);
        QCOMPARE(readImage(jpeg).size(), QSize(64, 32));

        QFile svg(fixture.filePath("矢量.svg"));
        QVERIFY(svg.open(QIODevice::WriteOnly));
        svg.write("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"80\" height=\"40\">"
                  "<rect width=\"40\" height=\"40\" fill=\"red\"/></svg>");
        svg.close();
        QVERIFY(catalog.open(svg.fileName()));
        const auto preview = readImage(svg.fileName(), nullptr, 20);
        QCOMPARE(preview.size(), QSize(20, 10));
        QCOMPARE(preview.pixelColor(4, 5), QColor(Qt::red));
        QCOMPARE(preview.pixelColor(16, 5).alpha(), 0);
    }
    void directoryAndSelection() {
        QTemporaryDir temp;
        for (auto name : {"图10.png", "图2.png", "图1.png"}) {
            QImage img(40, 20, QImage::Format_RGB32); img.fill(Qt::red);
            QVERIFY(img.save(temp.filePath(QString::fromUtf8(name))));
        }
        QFile noise(temp.filePath("ignore.txt")); QVERIFY(noise.open(QIODevice::WriteOnly)); noise.write("text"); noise.close();
        Catalog catalog;
        QVERIFY(catalog.open(temp.filePath("图2.png")));
        QCOMPARE(catalog.files().size(), 3);
        QCOMPARE(QFileInfo(catalog.files().at(0)).fileName(), QString("图1.png"));
        QCOMPARE(catalog.current(), 1);
        catalog.step(1); QCOMPARE(catalog.current(), 2);
#ifdef Q_OS_MACOS
        catalog.step(1); QCOMPARE(catalog.current(), 0);
        catalog.step(-1); QCOMPARE(catalog.current(), 2);
#else
        catalog.step(1); QCOMPARE(catalog.current(), 2);
#endif
        const auto previous = catalog.files();
        QVERIFY(!catalog.open(temp.filePath("missing")));
        QCOMPARE(catalog.files(), previous);
    }
    void emptyAndCorrupt() {
        QTemporaryDir temp; Catalog catalog;
        QVERIFY(catalog.open(temp.path())); QVERIFY(catalog.files().isEmpty());
        catalog.step(1); QCOMPARE(catalog.current(), -1);
        QFile bad(temp.filePath("broken.png")); QVERIFY(bad.open(QIODevice::WriteOnly)); bad.write("broken"); bad.close();
        QVERIFY(catalog.open(bad.fileName()));
        catalog.step(-1); QCOMPARE(catalog.current(), 0);
        QString error; QVERIFY(readImage(bad.fileName(), &error).isNull()); QVERIFY(!error.isEmpty());
    }
    void zoomAndRotation() {
        ImageCanvas canvas; canvas.resize(800,600); canvas.show();
        QImage image(1200,800,QImage::Format_RGB32); image.fill(Qt::green);
        canvas.setImage(image); canvas.fit();
        const double initial = canvas.zoom(); QVERIFY(initial > 0 && initial < 1);
        canvas.zoomBy(2); QVERIFY(canvas.zoom() > initial);
        canvas.actualSize(); QCOMPARE(canvas.zoom(), 1.0);
        canvas.rotate(); QCOMPARE(canvas.rotation(), 90);
        canvas.setImage(image); QCOMPARE(canvas.rotation(), 0);
    }
#ifdef Q_OS_MACOS
    void fittedImageDragsWindow() {
        MainWindow window;
        window.show();
        auto *canvas = window.canvas();
        QImage image(160, 120, QImage::Format_RGB32);
        image.fill(Qt::green);
        canvas->setImage(image);
        canvas->actualSize();
        QWidget *viewport = canvas->viewport();
        const QPoint start = viewport->rect().center();
        const QPoint delta(-40, -30);
        const QPoint windowBefore = window.pos();
        const int scrollBefore = canvas->horizontalScrollBar()->value();
        QCOMPARE(viewport->cursor().shape(), Qt::ArrowCursor);
        QTest::mousePress(viewport, Qt::LeftButton, Qt::NoModifier, start);
        QCOMPARE(viewport->cursor().shape(), Qt::ArrowCursor);
        QCOMPARE(window.pos(), windowBefore);
        QMouseEvent move(QEvent::MouseMove, start + delta, viewport->mapToGlobal(start + delta),
                         Qt::NoButton, Qt::LeftButton, Qt::NoModifier);
        QApplication::sendEvent(viewport, &move);
        QTest::mouseRelease(viewport, Qt::LeftButton, Qt::NoModifier, start);
        QCOMPARE(window.pos(), windowBefore + delta);
        QCOMPARE(canvas->horizontalScrollBar()->value(), scrollBefore);
    }
    void ordinaryDragPansOversizedImage() {
        MainWindow window;
        window.show();
        auto *canvas = window.canvas();
        QImage image(1600, 1200, QImage::Format_RGB32);
        image.fill(Qt::green);
        canvas->setImage(image);
        canvas->actualSize();
        canvas->zoomBy(2);
        QWidget *viewport = canvas->viewport();
        const QPoint start = viewport->rect().center();
        const QPoint end = start - QPoint(40, 30);
        const QPoint scrollBefore(canvas->horizontalScrollBar()->value(), canvas->verticalScrollBar()->value());
        const QPoint windowBefore = window.pos();
        QTest::mousePress(viewport, Qt::LeftButton, Qt::NoModifier, start);
        QCOMPARE(viewport->cursor().shape(), Qt::ClosedHandCursor);
        QMouseEvent move(QEvent::MouseMove, end, viewport->mapToGlobal(end), Qt::NoButton, Qt::LeftButton, Qt::NoModifier);
        QApplication::sendEvent(viewport, &move);
        QTest::mouseRelease(viewport, Qt::LeftButton, Qt::NoModifier, end);
        QCOMPARE(viewport->cursor().shape(), Qt::ArrowCursor);
        QCOMPARE(canvas->horizontalScrollBar()->value(), scrollBefore.x() + 40);
        QCOMPARE(canvas->verticalScrollBar()->value(), scrollBefore.y() + 30);
        QCOMPARE(window.pos(), windowBefore);
    }
    void wheelGrowsOrdinaryWindowToScreenLimit() {
        QTemporaryDir fixture;
        QImage image(240,160,QImage::Format_RGB32);
        image.fill(Qt::red);
        const auto path = fixture.filePath("sample.png");
        QVERIFY(image.save(path));
        MainWindow window;
        window.show();
        QVERIFY(window.openPath(path));
        auto *canvas = window.canvas();
        QTRY_VERIFY(canvas->hasImage());
        const auto wheel = [canvas](int delta) {
            auto *viewport = canvas->viewport();
            const QPoint center = viewport->rect().center();
            QWheelEvent event(center, viewport->mapToGlobal(center), {}, {0, delta},
                              Qt::NoButton, Qt::NoModifier, Qt::NoScrollPhase, false);
            QApplication::sendEvent(viewport, &event);
        };
        const QSize before = window.size();
        wheel(120);
        QVERIFY(window.width() > before.width());
        QVERIFY(window.height() > before.height());
        QCOMPARE(window.size(), QSize(264,176));
        for (int n = 0; n < 70; ++n)
            wheel(120);
        const auto capped = window.size();
        const auto scale = canvas->zoom();
        wheel(120);
        QCOMPARE(window.size(), capped);
        QVERIFY(canvas->zoom() > scale);
        QVERIFY(window.screen()->availableGeometry().contains(window.frameGeometry()));
        QVERIFY(!window.isMaximized() && !window.isFullScreen());
        wheel(-120);
        QCOMPARE(window.size(), capped);
        QVERIFY(canvas->zoom() < scale + 0.1);
    }
    void emptyWindowDoubleClickOpensFileChooser() {
        MainWindow window;
        window.show();
        QTest::mouseDClick(window.canvas()->viewport(), Qt::LeftButton);
        auto *chooser = qobject_cast<QFileDialog *>(QApplication::activeModalWidget());
        QVERIFY(chooser);
        chooser->reject();
        QVERIFY(window.isVisible());
        QVERIFY(!window.canvas()->hasImage());
    }
    void imageClickClosesWindowAndClearsImage_data() {
        QTest::addColumn<int>("gesture");
        QTest::newRow("double click") << 0;
        QTest::newRow("middle click") << 1;
        QTest::newRow("window close") << 2;
    }
    void imageClickClosesWindowAndClearsImage() {
        QFETCH(int, gesture);
        QTemporaryDir fixture;
        QImage image(240, 120, QImage::Format_RGB32);
        image.fill(Qt::green);
        const QString path = fixture.filePath("picture.png");
        QVERIFY(image.save(path));
        MainWindow window;
        window.show();
        const QString emptyTitle = window.windowTitle();
        QVERIFY(window.openPath(path));
        QTRY_VERIFY(window.canvas()->hasImage());
        QWidget *viewport = window.canvas()->viewport();
        const QPoint center = viewport->rect().center();
        if (gesture == 2)
            window.close();
        else if (gesture == 1)
            QTest::mouseClick(viewport, Qt::MiddleButton, Qt::NoModifier, center);
        else
            QTest::mouseDClick(viewport, Qt::LeftButton, Qt::NoModifier, center);
        QVERIFY(!window.isVisible());
        window.show();
        QVERIFY(!window.canvas()->hasImage());
        auto *stack = qobject_cast<QStackedWidget *>(window.centralWidget());
        QVERIFY(stack);
        QCOMPARE(stack->currentWidget(), window.canvas());
        QCOMPARE(window.windowTitle(), emptyTitle);
    }
    void reopenOffersFileWithoutShowingOldWindow() {
        QTemporaryDir fixture;
        QVERIFY(fixture.isValid());
        const QString path = fixture.filePath("next.png");
        QImage image(120, 80, QImage::Format_RGB32);
        image.fill(Qt::green);
        QVERIFY(image.save(path));

        MainWindow window;
        const auto visibleChooser = [&window]() -> QFileDialog * {
            for (auto *dialog : window.findChildren<QFileDialog *>()) {
                if (dialog->isVisible())
                    return dialog;
            }
            return nullptr;
        };
        window.show();
        window.close();
        window.chooseImage();
        auto *chooser = visibleChooser();
        QVERIFY(chooser);
        QVERIFY(!window.isVisible());
        window.chooseImage();
        QCOMPARE(visibleChooser(), chooser);
        chooser->reject();
        QVERIFY(!window.isVisible());
        QVERIFY(!visibleChooser());

        window.chooseImage();
        chooser = visibleChooser();
        QVERIFY(chooser);
        chooser->selectFile(path);
        static_cast<QDialog *>(chooser)->accept();
        QTRY_VERIFY(window.isVisible() && window.canvas()->hasImage());

        window.close();
        window.chooseImage();
        QVERIFY(visibleChooser());
        QVERIFY(window.openPath(path));
        QVERIFY(!visibleChooser());
        QTRY_VERIFY(window.canvas()->hasImage());
    }
#endif
    void thumbnailReadAndReset() {
        QTemporaryDir temp; QImage image(100, 200, QImage::Format_RGB32); image.fill(Qt::yellow);
        QVERIFY(image.save(temp.filePath("portrait.png")));
        ImageListModel model; model.setFiles({temp.filePath("portrait.png")});
        model.request(0);
        QTRY_VERIFY_WITH_TIMEOUT(model.image(0) != nullptr,10000);
        QCOMPARE(model.imageSize(0), QSize(100,200));
        model.setFiles({}); QCOMPARE(model.rowCount(), 0); QVERIFY(model.image(0)==nullptr);
    }
    void extremeAspectRatioAndPreviewReuse() {
        QTemporaryDir fixture;
        QVERIFY(fixture.isValid());
        QStringList paths;
        for (const QSize size : {QSize(20000,4), QSize(4,20000)}) {
            QImage image(size, QImage::Format_RGB32);
            image.fill(Qt::green);
            paths << fixture.filePath(QString::number(size.width()) + ".png");
            QVERIFY(image.save(paths.last()));
        }
        ImageListModel model;
        model.setFiles(paths);
        QSignalSpy changed(&model, &QAbstractItemModel::dataChanged);
        model.request(1);
        QTRY_VERIFY(model.image(1));
        QCOMPARE(model.image(1)->size(), QSize(1,384));
        QCOMPARE(changed.size(), 1);
        QCOMPARE(qvariant_cast<QModelIndex>(changed.first()[0]).row(), 1);
        QCOMPARE(qvariant_cast<QModelIndex>(changed.first()[1]).row(), 1);
        model.request(0);
        QTRY_VERIFY(model.image(0));
        QCOMPARE(model.image(0)->size(), QSize(384,1));
        const auto cachedKey = model.image(0)->cacheKey();
        model.setPreviewSize(1600);
        model.request(0);
        model.request(1);
        QTRY_VERIFY(model.image(0) && model.image(1));
        QCOMPARE(model.image(0)->size(), QSize(1600,1));
        QCOMPARE(model.image(1)->size(), QSize(1,1600));
        model.setPreviewSize(384);
        QVERIFY(model.image(0) && model.image(1));
        QCOMPARE(model.image(0)->cacheKey(), cachedKey);
    }
    void leavingSingleViewWhileDecoding_data() {
        QTest::addColumn<int>("mode");
        QTest::newRow("thumbnails") << 0;
        QTest::newRow("continuous") << 2;
    }
    void leavingSingleViewWhileDecoding() {
        QFETCH(int, mode);
        QTemporaryDir fixture;
        QImage image(2400,1800,QImage::Format_RGB32);
        image.fill(Qt::darkYellow);
        const auto path = fixture.filePath("large.png");
        QVERIFY(image.save(path));
        MainWindow window;
        window.resize(740,460);
        window.show();
        QVERIFY(window.openPath(path));
        window.setMode(mode);
        const auto geometry = window.geometry();
        auto *list = window.findChild<QListView *>();
        QVERIFY(list && list->isVisible());
        QTest::qWait(350);
        QCOMPARE(window.mode(), mode);
        QCOMPARE(window.geometry(), geometry);
        QVERIFY(!window.canvas()->hasImage());
        window.setMode(1);
        QTRY_COMPARE(window.canvas()->scene()->items().first()->boundingRect().size(), QSizeF(image.size()));
    }
    void firstImagePrecedesDirectoryListing() {
        QTemporaryDir fixture;
        QImage image(57,31,QImage::Format_RGB32);
        image.fill(Qt::cyan);
        for (const auto *name : {"2.png","20.png","1.png"})
            QVERIFY(image.save(fixture.filePath(name)));
        MainWindow window;
        window.show();
        auto *list = window.findChild<QListView *>();
        QVERIFY(list);
        auto *model = list->model();
        bool imageWasAlreadyDisplayed = false;
        connect(model, &QAbstractItemModel::modelReset, &window, [&] {
            if (model->rowCount() == 3)
                imageWasAlreadyDisplayed = window.canvas()->hasImage();
        });
        QVERIFY(window.openPath(fixture.filePath("2.png")));
        QCOMPARE(model->rowCount(), 1);
        QTRY_COMPARE(model->rowCount(), 3);
        QVERIFY(imageWasAlreadyDisplayed);
        QCOMPARE(list->currentIndex().data().toString(), QString("2.png"));
        QCOMPARE(model->index(0,0).data().toString(), QString("1.png"));
        QCOMPARE(model->index(2,0).data().toString(), QString("20.png"));
        QTest::keyClick(&window, Qt::Key_Right);
        QCOMPARE(list->currentIndex().data().toString(), QString("20.png"));
    }
    void latestSelectionWins() {
        QTemporaryDir temp;
        QImage first(2000,1000,QImage::Format_RGB32);first.fill(Qt::red);QVERIFY(first.save(temp.filePath("1.png")));
        QImage last(80,40,QImage::Format_RGB32);last.fill(Qt::green);QVERIFY(last.save(temp.filePath("2.png")));
        MainWindow window;
        for(int i=0;i<12;++i) QVERIFY(window.openPath(temp.filePath("1.png")));
        QVERIFY(window.openPath(temp.filePath("2.png")));
        QTRY_VERIFY_WITH_TIMEOUT(window.canvas()->hasImage(),10000);
        // The rendered current image is the final selection, including after the first decode completes.
        QTest::qWait(100);
        QCOMPARE(window.canvas()->scene()->items().first()->boundingRect().size(), QSizeF(80,40));
    }
    void windowFlow() {
        QTemporaryDir temp; QImage image(90,160,QImage::Format_RGB32); image.fill(Qt::blue);
        QVERIFY(image.save(temp.filePath("sample.png")));
        MainWindow window; window.show();
        QVERIFY(window.openPath(temp.path())); QCOMPARE(window.mode(), 0);
        window.setMode(1); QCOMPARE(window.mode(), 1);
        QTRY_VERIFY_WITH_TIMEOUT(window.canvas()->hasImage(),10000);
        QVERIFY(QDir().mkpath("test-output"));
        QVERIFY(window.grab().save("test-output/single.png"));
        window.setMode(2); QCOMPARE(window.mode(), 2);
        QTest::qWait(150); QVERIFY(window.grab().save("test-output/continuous.png"));
        window.setMode(0); QCOMPARE(window.mode(), 0);
        QTest::qWait(100); QVERIFY(window.grab().save("test-output/grid.png"));
        QFile bad(temp.filePath("broken.png")); QVERIFY(bad.open(QIODevice::WriteOnly)); bad.write("bad"); bad.close();
        QVERIFY(window.openPath(bad.fileName()));
        QTRY_VERIFY_WITH_TIMEOUT(!window.canvas()->error().isEmpty(),10000);
        QVERIFY(!window.canvas()->hasImage());
    }
};
QTEST_MAIN(ViewerTests)
#include "viewer_tests.moc"
