#include <QtTest>
#include <QTemporaryDir>
#include <QImage>
#include <QFile>
#include <QListView>
#include <QStackedWidget>
#include <QFileInfo>
#include <QGraphicsItem>
#include <QLabel>
#include <QDialog>
#include <QTabWidget>
#include "imagelistmodel.h"
#include "catalog.h"
#include "imagecanvas.h"
#include "mainwindow.h"
class ViewerTests : public QObject {
    Q_OBJECT
private slots:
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
        catalog.step(1); QCOMPARE(catalog.current(), 2);
        const auto previous = catalog.files();
        QVERIFY(!catalog.open(temp.filePath("missing")));
        QCOMPARE(catalog.files(), previous);
    }
    void emptyAndCorrupt() {
        QTemporaryDir temp; Catalog catalog;
        QVERIFY(catalog.open(temp.path())); QVERIFY(catalog.files().isEmpty());
        QFile bad(temp.filePath("broken.png")); QVERIFY(bad.open(QIODevice::WriteOnly)); bad.write("broken"); bad.close();
        QVERIFY(catalog.open(bad.fileName()));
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
    void thumbnailReadAndReset() {
        QTemporaryDir temp; QImage image(100, 200, QImage::Format_RGB32); image.fill(Qt::yellow);
        QVERIFY(image.save(temp.filePath("portrait.png")));
        ImageListModel model; model.setFiles({temp.filePath("portrait.png")});
        model.request(0);
        QTRY_VERIFY_WITH_TIMEOUT(model.image(0) != nullptr,10000);
        QCOMPARE(model.imageSize(0), QSize(100,200));
        model.setFiles({}); QCOMPARE(model.rowCount(), 0); QVERIFY(model.image(0)==nullptr);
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
