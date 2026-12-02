#include "imagecanvas.h"
#include <QApplication>
#include <QGraphicsPixmapItem>
#include <QLabel>
#include <QScrollBar>
#include <QWheelEvent>
#include <QMouseEvent>
ImageCanvas::ImageCanvas(QWidget *parent) : QGraphicsView(parent) {
    setScene(new QGraphicsScene(this)); item_ = scene()->addPixmap(QPixmap());
    item_->setTransformationMode(Qt::SmoothTransformation);
    setBackgroundBrush(QColor("#17191d")); setFrameShape(QFrame::NoFrame);
    setTransformationAnchor(AnchorUnderMouse);
#ifdef Q_OS_MACOS
    viewport()->setCursor(Qt::ArrowCursor);
#else
    setDragMode(ScrollHandDrag);
#endif
    setRenderHint(QPainter::SmoothPixmapTransform); setFocusPolicy(Qt::StrongFocus);
    message_ = new QLabel(viewport()); message_->setAlignment(Qt::AlignCenter); message_->setWordWrap(true);
    message_->setStyleSheet("color: #bbc0ca; font-size: 17px; background: transparent; padding: 30px;");
    message_->setAttribute(Qt::WA_TransparentForMouseEvents);
    showPlaceholder();
}
void ImageCanvas::setMessage(const QString &text, bool isError) {
#ifdef Q_OS_MACOS
    dragTarget_ = DragTarget::None;
#endif
    image_ = {}; item_->setPixmap({}); error_ = isError ? text : QString();
    message_->setText(text); message_->setGeometry(viewport()->rect()); message_->show();
}
void ImageCanvas::showPlaceholder() {
#ifdef Q_OS_MACOS
    setMessage("双击打开图片\n\n也可以将图片或文件夹拖到这里");
#else
    setMessage("打开图片，开始浏览\n\n也可以将图片或文件夹拖到这里");
#endif
    scene()->setSceneRect(QRectF());
    fit();
}
void ImageCanvas::setImage(const QImage &image) {
    image_ = image; error_.clear(); rotation_ = 0; item_->setRotation(0);
    item_->setPixmap(QPixmap::fromImage(image)); item_->setTransformOriginPoint(item_->boundingRect().center());
    scene()->setSceneRect(item_->sceneBoundingRect()); message_->hide(); fit();
}
double ImageCanvas::zoom() const { return transform().m11(); }
void ImageCanvas::fit() {
    fitting_ = true; resetTransform();
    if(hasImage()) { fitInView(item_,Qt::KeepAspectRatio); if(zoom() > 1) resetTransform(); centerOn(item_); }
    emit zoomChanged();
}
void ImageCanvas::actualSize() { fitting_ = false; resetTransform(); centerOn(item_); emit zoomChanged(); }
void ImageCanvas::zoomBy(double factor) {
    if(!hasImage()) return;
    fitting_ = false; const double target = qBound(0.02, zoom()*factor, 16.0); scale(target/zoom(),target/zoom()); emit zoomChanged();
}
void ImageCanvas::rotate() { if(!hasImage()) return; rotation_ = (rotation_+90)%360; item_->setRotation(rotation_); scene()->setSceneRect(item_->sceneBoundingRect()); if(fitting_) fit(); }
void ImageCanvas::resizeEvent(QResizeEvent *event) { QGraphicsView::resizeEvent(event); message_->setGeometry(viewport()->rect()); if(fitting_) fit(); }
void ImageCanvas::wheelEvent(QWheelEvent *event) {
    if(event->modifiers() & Qt::ControlModifier) { const int delta = event->angleDelta().y() ? event->angleDelta().y() : event->pixelDelta().y(); if(delta) zoomBy(delta>0 ? 1.2 : 1/1.2); event->accept(); }
    else QGraphicsView::wheelEvent(event);
}

#ifdef Q_OS_MACOS
void ImageCanvas::mousePressEvent(QMouseEvent *event) {
    if (hasImage() && event->button() == Qt::MiddleButton) {
        event->accept();
        emit closeImageRequested();
        return;
    }
    if (hasImage() && event->button() == Qt::LeftButton) {
        // On macOS, Qt's ControlModifier denotes the Command key.
        const bool panImage = event->modifiers().testFlag(Qt::ControlModifier);
        dragTarget_ = panImage ? DragTarget::Image : DragTarget::Window;
        dragOrigin_ = event->globalPosition().toPoint();
        dragStart_ = panImage ? QPoint(horizontalScrollBar()->value(), verticalScrollBar()->value())
                              : window()->pos();
        dragStarted_ = false;
        event->accept();
        return;
    }
    QGraphicsView::mousePressEvent(event);
}

void ImageCanvas::mouseMoveEvent(QMouseEvent *event) {
    if (dragTarget_ == DragTarget::None || !event->buttons().testFlag(Qt::LeftButton)) {
        QGraphicsView::mouseMoveEvent(event);
        return;
    }
    event->accept();
    const QPoint delta = event->globalPosition().toPoint() - dragOrigin_;
    if (!dragStarted_ && delta.manhattanLength() < QApplication::startDragDistance())
        return;
    dragStarted_ = true;
    if (dragTarget_ == DragTarget::Image) {
        horizontalScrollBar()->setValue(dragStart_.x() - delta.x());
        verticalScrollBar()->setValue(dragStart_.y() - delta.y());
    } else if (!window()->isFullScreen() && !window()->isMaximized()) {
        window()->move(dragStart_ + delta);
    }
}

void ImageCanvas::mouseReleaseEvent(QMouseEvent *event) {
    if (event->button() == Qt::LeftButton && dragTarget_ != DragTarget::None) {
        dragTarget_ = DragTarget::None;
        event->accept();
        return;
    }
    QGraphicsView::mouseReleaseEvent(event);
}
#endif

void ImageCanvas::mouseDoubleClickEvent(QMouseEvent *event) {
#ifdef Q_OS_MACOS
    if (event->button() != Qt::LeftButton) {
        QGraphicsView::mouseDoubleClickEvent(event);
        return;
    }
    dragTarget_ = DragTarget::None;
    event->accept();
    if (!hasImage()) {
        emit openImageRequested();
    } else {
        const QPointF imagePosition = item_->mapFromScene(mapToScene(event->position().toPoint()));
        if (item_->boundingRect().contains(imagePosition))
            emit closeImageRequested();
    }
#else
    if (fitting_) actualSize(); else fit();
    event->accept();
#endif
}
