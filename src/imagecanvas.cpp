#include "imagecanvas.h"
#include <QApplication>
#include <QGraphicsPixmapItem>
#include <QLabel>
#include <QScrollBar>
#include <QWheelEvent>
#include <QMouseEvent>
#include <QMovie>
#include <cmath>
ImageCanvas::ImageCanvas(QWidget *parent) : QGraphicsView(parent) {
    setScene(new QGraphicsScene(this)); item_ = scene()->addPixmap(QPixmap());
    item_->setTransformationMode(Qt::SmoothTransformation);
    setFrameShape(QFrame::NoFrame);
    setTransformationAnchor(AnchorUnderMouse);
#ifdef Q_OS_MACOS
    viewport()->setAutoFillBackground(false);
    viewport()->setCursor(Qt::ArrowCursor);
    longPress_.setSingleShot(true);
    longPress_.setInterval(450);
    connect(&longPress_, &QTimer::timeout, this, [this] {
        infoHeld_ = true;
        emit infoRequested(true);
    });
#else
    setBackgroundBrush(QColor("#17191d"));
    setDragMode(ScrollHandDrag);
#endif
    setRenderHint(QPainter::SmoothPixmapTransform); setFocusPolicy(Qt::StrongFocus);
    message_ = new QLabel(viewport()); message_->setAlignment(Qt::AlignCenter); message_->setWordWrap(true);
#ifdef Q_OS_MACOS
    message_->setStyleSheet("font-size: 17px; background: transparent; padding: 30px;");
#else
    message_->setStyleSheet("color: #bbc0ca; font-size: 17px; background: transparent; padding: 30px;");
#endif
    message_->setAttribute(Qt::WA_TransparentForMouseEvents);
    movie_ = new QMovie(this);
    connect(movie_, &QMovie::frameChanged, this, [this] {
        if (hasImage())
            item_->setPixmap(movie_->currentPixmap());
    });
    showPlaceholder();
}
void ImageCanvas::setMessage(const QString &text, bool isError) {
#ifdef Q_OS_MACOS
    longPress_.stop();
    zoomStop_.invalidate();
    pendingWheelMovement_ = 0;
    if (infoHeld_) {
        infoHeld_ = false;
        emit infoRequested(false);
    }
    dragTarget_ = DragTarget::None;
    viewport()->setCursor(Qt::ArrowCursor);
#endif
    stopMovie();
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
    stopMovie();
    image_ = image; error_.clear(); rotation_ = 0; item_->setRotation(0);
    item_->setPixmap(QPixmap::fromImage(image)); item_->setTransformOriginPoint(item_->boundingRect().center());
    scene()->setSceneRect(item_->sceneBoundingRect()); message_->hide(); fit();
}
void ImageCanvas::playGif(const QString &path) {
    movie_->setFormat("gif");
    movie_->setFileName(path);
    if (isVisible() && movie_->isValid())
        movie_->start();
}
void ImageCanvas::stopMovie() {
    movie_->stop();
    if (!movie_->fileName().isEmpty())
        movie_->setFileName({});
}
void ImageCanvas::showEvent(QShowEvent *event) {
    QGraphicsView::showEvent(event);
    if (movie_->state() == QMovie::Paused)
        movie_->setPaused(false);
    else if (!movie_->fileName().isEmpty() && movie_->currentFrameNumber() < 0)
        movie_->start();
}
void ImageCanvas::hideEvent(QHideEvent *event) {
#ifdef Q_OS_MACOS
    longPress_.stop();
    dragTarget_ = DragTarget::None;
    viewport()->setCursor(Qt::ArrowCursor);
    if (infoHeld_) {
        infoHeld_ = false;
        emit infoRequested(false);
    }
#endif
    if (movie_->state() == QMovie::Running)
        movie_->setPaused(true);
    QGraphicsView::hideEvent(event);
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
#ifdef Q_OS_MACOS
    if (hasImage()) {
        const int pixels = event->pixelDelta().y();
        const int angle = event->angleDelta().y();
        if (infoHeld_)
            emit infoScrolled(pixels ? pixels : angle / 3);
        else if (pixels || angle)
            applyWheelZoom(pixels ? pixels * 0.0025 : angle * std::log(1.2) / 120.0);
        event->accept();
        return;
    }
#endif
    if(event->modifiers() & Qt::ControlModifier) { const int delta = event->angleDelta().y() ? event->angleDelta().y() : event->pixelDelta().y(); if(delta) zoomBy(delta>0 ? 1.2 : 1/1.2); event->accept(); }
    else QGraphicsView::wheelEvent(event);
}

bool ImageCanvas::imageContains(const QPoint &point) const {
    return hasImage() && item_->boundingRect().contains(item_->mapFromScene(mapToScene(point)));
}

#ifdef Q_OS_MACOS
void ImageCanvas::applyWheelZoom(double movement) {
    const int direction = movement > 0 ? 1 : -1;
    if (zoomStop_.isValid()) {
        if (direction == zoomDirection_) {
            pendingWheelMovement_ += movement;
            if (zoomStop_.elapsed() < 125 && std::abs(pendingWheelMovement_) < .14)
                return;
            movement = pendingWheelMovement_;
        }
        zoomStop_.invalidate();
        pendingWheelMovement_ = 0;
    }

    const double current = zoom();
    const double target = qBound(0.02, current * std::exp(qBound(-2.0, movement, 2.0)), 16.0);
    const double tick = direction > 0 ? (std::floor(current * 10 + .000001) + 1) / 10
                                      : (std::ceil(current * 10 - .000001) - 1) / 10;
    const bool snapped = direction > 0 ? target >= tick : target <= tick;
    zoomBy((snapped ? tick : target) / current);
    if (snapped) {
        zoomDirection_ = direction;
        zoomStop_.start();
    }
    emit wheelZoomed(zoom(), snapped, zoom() > current);
}

void ImageCanvas::mousePressEvent(QMouseEvent *event) {
    if (hasImage() && event->button() == Qt::MiddleButton) {
        event->accept();
        emit closeImageRequested();
        return;
    }
    if (hasImage() && event->button() == Qt::LeftButton) {
        const bool onImage = imageContains(event->position().toPoint());
        const bool canPan = horizontalScrollBar()->maximum() > horizontalScrollBar()->minimum()
                         || verticalScrollBar()->maximum() > verticalScrollBar()->minimum();
        // On macOS, Qt's ControlModifier denotes the Command key.
        const bool command = event->modifiers().testFlag(Qt::ControlModifier);
        const bool panImage = command || (onImage && canPan);
        dragTarget_ = panImage ? DragTarget::Image : DragTarget::Window;
        if (panImage && canPan)
            viewport()->setCursor(Qt::ClosedHandCursor);
        dragOrigin_ = event->globalPosition().toPoint();
        dragStart_ = panImage ? QPoint(horizontalScrollBar()->value(), verticalScrollBar()->value())
                              : window()->pos();
        dragStarted_ = false;
        if (!command && onImage)
            longPress_.start();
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
    if (infoHeld_)
        return;
    if (!dragStarted_ && delta.manhattanLength() < QApplication::startDragDistance())
        return;
    dragStarted_ = true;
    longPress_.stop();
    if (dragTarget_ == DragTarget::Image) {
        horizontalScrollBar()->setValue(dragStart_.x() - delta.x());
        verticalScrollBar()->setValue(dragStart_.y() - delta.y());
    } else if (!window()->isFullScreen() && !window()->isMaximized()) {
        window()->move(dragStart_ + delta);
    }
}

void ImageCanvas::mouseReleaseEvent(QMouseEvent *event) {
    if (event->button() == Qt::LeftButton && dragTarget_ != DragTarget::None) {
        longPress_.stop();
        if (infoHeld_) {
            infoHeld_ = false;
            emit infoRequested(false);
        }
        dragTarget_ = DragTarget::None;
        viewport()->setCursor(Qt::ArrowCursor);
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
    viewport()->setCursor(Qt::ArrowCursor);
    longPress_.stop();
    event->accept();
    if (!hasImage()) {
        emit openImageRequested();
    } else {
        if (imageContains(event->position().toPoint()))
            emit closeImageRequested();
    }
#else
    if (fitting_) actualSize(); else fit();
    event->accept();
#endif
}
