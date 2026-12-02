#pragma once
#include <QGraphicsView>
#include <QImage>
class QGraphicsPixmapItem;
class QLabel;
class ImageCanvas : public QGraphicsView {
    Q_OBJECT
public:
    explicit ImageCanvas(QWidget *parent = nullptr);
    void setImage(const QImage &image);
    void setMessage(const QString &text, bool isError = false);
    void showPlaceholder();
    void fit(); void actualSize(); void zoomBy(double factor); void rotate();
    double zoom() const;
    int rotation() const { return rotation_; }
    bool hasImage() const { return !image_.isNull(); }
    QString error() const { return error_; }
signals:
    void navigate(int delta);
    void zoomChanged();
    void openImageRequested();
    void closeImageRequested();
protected:
    void resizeEvent(QResizeEvent *) override;
    void wheelEvent(QWheelEvent *) override;
#ifdef Q_OS_MACOS
    void mousePressEvent(QMouseEvent *) override;
    void mouseMoveEvent(QMouseEvent *) override;
    void mouseReleaseEvent(QMouseEvent *) override;
#endif
    void mouseDoubleClickEvent(QMouseEvent *) override;
private:
    QGraphicsPixmapItem *item_;
    QLabel *message_;
    QImage image_;
    QString error_;
    bool fitting_ = true;
    int rotation_ = 0;
#ifdef Q_OS_MACOS
    enum class DragTarget { None, Window, Image };
    DragTarget dragTarget_ = DragTarget::None;
    QPoint dragOrigin_;
    QPoint dragStart_;
    bool dragStarted_ = false;
#endif
};
