#pragma once
#include <QGraphicsView>
#include <QImage>
#include <QElapsedTimer>
#include <QTimer>
class QGraphicsPixmapItem;
class QLabel;
class QMovie;
class ImageCanvas : public QGraphicsView {
    Q_OBJECT
public:
    explicit ImageCanvas(QWidget *parent = nullptr);
    void setImage(const QImage &image);
    void playGif(const QString &path);
    void setMessage(const QString &text, bool isError = false);
    void showPlaceholder();
    void fit(); void actualSize(); void zoomBy(double factor); void rotate();
    double zoom() const;
    int rotation() const { return rotation_; }
    bool hasImage() const { return !image_.isNull(); }
    const QImage &image() const { return image_; }
    QString error() const { return error_; }
signals:
    void navigate(int delta);
    void zoomChanged();
    void openImageRequested();
    void closeImageRequested();
    void infoRequested(bool visible);
    void infoScrolled(int distance);
    void wheelZoomed(double scale, bool snapped, bool enlarged);
protected:
    void resizeEvent(QResizeEvent *) override;
    void wheelEvent(QWheelEvent *) override;
    void showEvent(QShowEvent *) override;
    void hideEvent(QHideEvent *) override;
#ifdef Q_OS_MACOS
    void mousePressEvent(QMouseEvent *) override;
    void mouseMoveEvent(QMouseEvent *) override;
    void mouseReleaseEvent(QMouseEvent *) override;
#endif
    void mouseDoubleClickEvent(QMouseEvent *) override;
private:
    bool imageContains(const QPoint &point) const;
    void stopMovie();
    QGraphicsPixmapItem *item_;
    QLabel *message_;
    QMovie *movie_;
    QImage image_;
    QString error_;
    bool fitting_ = true;
    int rotation_ = 0;
#ifdef Q_OS_MACOS
    void applyWheelZoom(double movement);
    QElapsedTimer zoomStop_;
    double pendingWheelMovement_ = 0;
    int zoomDirection_ = 0;
    enum class DragTarget { None, Window, Image };
    DragTarget dragTarget_ = DragTarget::None;
    QPoint dragOrigin_;
    QPoint dragStart_;
    bool dragStarted_ = false;
    bool infoHeld_ = false;
    QTimer longPress_;
#endif
};
