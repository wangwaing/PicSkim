#include "imagecanvas.h"
#include <QGraphicsPixmapItem>
#include <QLabel>
#include <QWheelEvent>
#include <QMouseEvent>
ImageCanvas::ImageCanvas(QWidget *parent) : QGraphicsView(parent) {
    setScene(new QGraphicsScene(this)); item_ = scene()->addPixmap(QPixmap());
    item_->setTransformationMode(Qt::SmoothTransformation);
    setBackgroundBrush(QColor("#17191d")); setFrameShape(QFrame::NoFrame);
    setDragMode(ScrollHandDrag); setTransformationAnchor(AnchorUnderMouse);
    setRenderHint(QPainter::SmoothPixmapTransform); setFocusPolicy(Qt::StrongFocus);
    message_ = new QLabel(viewport()); message_->setAlignment(Qt::AlignCenter); message_->setWordWrap(true);
    message_->setStyleSheet("color: #bbc0ca; font-size: 17px; background: transparent; padding: 30px;");
    message_->setAttribute(Qt::WA_TransparentForMouseEvents);
    setMessage("打开图片，开始浏览\n\n也可以将图片或文件夹拖到这里");
}
void ImageCanvas::setMessage(const QString &text, bool isError) {
    image_ = {}; item_->setPixmap({}); error_ = isError ? text : QString();
    message_->setText(text); message_->setGeometry(viewport()->rect()); message_->show();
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
void ImageCanvas::mouseDoubleClickEvent(QMouseEvent *event) { if(fitting_) actualSize(); else fit(); event->accept(); }
