#include "imagelistmodel.h"
#include "catalog.h"
#include <QFutureWatcher>
#include <QtConcurrent>
#include <QFileInfo>
#include <QPainter>
#include <QListView>
ImageListModel::ImageListModel(QObject *parent) : QAbstractListModel(parent) { pool_.setMaxThreadCount(2); }
void ImageListModel::setFiles(const QStringList &files) {
    beginResetModel(); ++generation_; pool_.clear(); files_=files; cache_.clear(); pending_.clear(); failed_.clear(); sizes_.clear(); endResetModel();
}
void ImageListModel::setPreviewSize(int side) { if(side == maxSide_) return; maxSide_ = side; setFiles(files_); }
int ImageListModel::rowCount(const QModelIndex &parent) const { return parent.isValid() ? 0 : files_.size(); }
QVariant ImageListModel::data(const QModelIndex &index, int role) const {
    if(!index.isValid() || index.row() >= files_.size()) return {};
    if(role==Qt::DisplayRole) return QFileInfo(files_[index.row()]).fileName();
    if(role==Qt::ToolTipRole) return files_[index.row()];
    return {};
}
const QImage *ImageListModel::image(int row) const { return cache_.object(row); }
void ImageListModel::request(int row) const {
    if(row < 0 || row >= files_.size() || cache_.contains(row) || pending_.contains(row) || failed_.contains(row)) return;
    // Keep rapid scrolling from queuing a whole directory.
    if(pending_.size() >= 6) return;
    pending_.insert(row); const int generation = generation_;
    auto *self = const_cast<ImageListModel *>(this);
    auto *watcher = new QFutureWatcher<QImage>(self);
    connect(watcher,&QFutureWatcher<QImage>::finished,self,[self,watcher,row,generation] {
        if(watcher->isCanceled()) { watcher->deleteLater(); return; }
        QImage img=watcher->result(); watcher->deleteLater();
        if(generation != self->generation_) return;
        self->pending_.remove(row);
        if(img.isNull()) self->failed_.insert(row);
        else { self->sizes_.insert(row,img.size()); self->cache_.insert(row,new QImage(img),qMax(1,int(img.sizeInBytes()/1024))); }
        // Repaint visible placeholders too, so deferred requests are scheduled.
        emit self->dataChanged(self->index(0),self->index(self->rowCount()-1));
    });
    const QString path = files_[row]; const int maxSide = maxSide_;
    watcher->setFuture(QtConcurrent::run(&pool_,[path,maxSide] { return readImage(path,nullptr,maxSide); }));
}
QSize ImageDelegate::sizeHint(const QStyleOptionViewItem &option, const QModelIndex &index) const {
    if(!continuous) return {208,190};
    const auto *view = qobject_cast<const QListView *>(parent());
    const int width = view ? qMax(100,view->viewport()->width()-24) : qMax(100,option.rect.width()-24);
    const QSize size=model_->imageSize(index.row());
    return {width,size.isValid() ? qBound(90,int(double(width)*size.height()/size.width())+38,12000) : 450};
}
void ImageDelegate::paint(QPainter *p,const QStyleOptionViewItem &opt,const QModelIndex &index) const {
    p->save(); p->setRenderHint(QPainter::SmoothPixmapTransform);
    QRect area=opt.rect.adjusted(6,6,-6,-6);
    const bool selected = opt.state & QStyle::State_Selected;
#ifdef Q_OS_MACOS
    QColor surface = opt.palette.color(selected ? QPalette::Highlight : QPalette::Base);
    surface.setAlphaF(selected ? 0.88 : 0.55);
    const QColor text = opt.palette.color(selected ? QPalette::HighlightedText : QPalette::Text);
    p->setRenderHint(QPainter::Antialiasing);
    p->setPen(Qt::NoPen);
    p->setBrush(surface);
    p->drawRoundedRect(area, 10, 10);
#else
    p->fillRect(area,selected ? QColor("#34485e") : QColor("#22262c"));
    const QColor text("#d0d5dd");
#endif
    QRect frame=area.adjusted(10,10,-10,-30);
    if(const auto *img=model_->image(index.row())) {
        QSize size=img->size().scaled(frame.size(),Qt::KeepAspectRatio);
        QRect target(QPoint(0,0),size); target.moveCenter(frame.center()); p->drawImage(target,*img);
    } else {
#ifdef Q_OS_MACOS
        p->setPen(text);
#else
        p->setPen(QColor("#939da9"));
#endif
        p->drawText(frame,Qt::AlignCenter,model_->failed(index.row()) ? "无法读取图片" : "正在读取…"); model_->request(index.row());
    }
    p->setPen(text);
    p->drawText(area.adjusted(10,area.height()-27,-10,-4),Qt::AlignCenter,p->fontMetrics().elidedText(index.data().toString(),Qt::ElideMiddle,area.width()-20));
    p->restore();
}
