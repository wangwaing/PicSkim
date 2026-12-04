#include "imagelistmodel.h"
#include "catalog.h"
#include <QFutureWatcher>
#include <QtConcurrent>
#include <QFileInfo>
#include <QPainter>
#include <QListView>
ImageListModel::ImageListModel(QObject *parent) : QAbstractListModel(parent) { pool_.setMaxThreadCount(2); }
void ImageListModel::setFiles(const QStringList &files) {
    beginResetModel();
    ++generation_;
    for (auto &task : pending_)
        task.cancel();
    files_ = files;
    cache_.clear();
    pending_.clear();
    failed_.clear();
    sizes_.clear();
    throttled_ = false;
    endResetModel();
}
void ImageListModel::setPreviewSize(int side) { maxSide_ = side; }
int ImageListModel::rowCount(const QModelIndex &parent) const { return parent.isValid() ? 0 : files_.size(); }
QVariant ImageListModel::data(const QModelIndex &index, int role) const {
    if(!index.isValid() || index.row() >= files_.size()) return {};
    if(role==Qt::DisplayRole) return QFileInfo(files_[index.row()]).fileName();
    if(role==Qt::ToolTipRole) return files_[index.row()];
    return {};
}
const QImage *ImageListModel::image(int row) const {
    return row >= 0 && row < files_.size() ? cache_.object({files_[row], maxSide_}) : nullptr;
}
void ImageListModel::request(int row) const {
    const PreviewRequest request{row, maxSide_};
    if (row < 0 || row >= files_.size() || image(row) || pending_.contains(request) || failed_.contains(request))
        return;
    // Keep rapid scrolling from queuing a whole directory.
    if (pending_.size() >= 6) {
        throttled_ = true;
        return;
    }
    const int generation = generation_;
    const PreviewKey key{files_[row], maxSide_};
    auto *self = const_cast<ImageListModel *>(this);
    auto *watcher = new QFutureWatcher<QImage>(self);
    connect(watcher, &QFutureWatcher<QImage>::finished, self, [self, watcher, request, key, generation] {
        watcher->deleteLater();
        if (generation != self->generation_)
            return;
        self->pending_.remove(request);
        if (!watcher->isCanceled()) {
            QImage image = watcher->result();
            const bool currentSize = key.second == self->maxSide_;
            if (image.isNull()) {
                self->failed_.insert(request);
            } else {
                const auto size = image.size();
                const bool newSize = !self->sizes_.contains(request);
                self->sizes_.insert(request, size);
                const int cost = qMax(1, int((image.sizeInBytes() + 1023) / 1024));
                self->cache_.insert(key, new QImage(std::move(image)), cost);
                if (currentSize && newSize)
                    emit self->previewSizeDiscovered(size);
            }
            if (currentSize) {
                const auto index = self->index(request.first);
                emit self->dataChanged(index, index);
            }
        }
        if (self->pending_.isEmpty() && self->throttled_) {
            self->throttled_ = false;
            emit self->previewSlotsAvailable();
        }
    });
    const auto task = QtConcurrent::run(&pool_, [key] { return readImage(key.first, nullptr, key.second); });
    pending_.insert(request, task);
    watcher->setFuture(task);
}
int ImageDelegate::continuousHeight(int width, QSize image) {
    return image.isValid() ? qBound(90, int(double(width) * image.height() / image.width()) + 38, 12000) : 450;
}
QSize ImageDelegate::sizeHint(const QStyleOptionViewItem &option, const QModelIndex &index) const {
    if(!continuous) return {208,190};
    const auto *view = qobject_cast<const QListView *>(parent());
    const int width = view ? qMax(100,view->viewport()->width()-24) : qMax(100,option.rect.width()-24);
    return {width, continuousHeight(width, model_->imageSize(index.row()))};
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
        QSize size=img->size().scaled(frame.size(),Qt::KeepAspectRatio).expandedTo(QSize(1,1));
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
