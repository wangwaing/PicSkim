#pragma once
#include <QAbstractListModel>
#include <QCache>
#include <QFuture>
#include <QSet>
#include <QThreadPool>
#include <QStyledItemDelegate>
#include <QImage>
class ImageListModel : public QAbstractListModel {
    Q_OBJECT
public:
    explicit ImageListModel(QObject *parent = nullptr);
    void setFiles(const QStringList &files);
    void setPreviewSize(int side);
    int rowCount(const QModelIndex &parent = {}) const override;
    QVariant data(const QModelIndex &index, int role) const override;
    void request(int row) const;
    const QImage *image(int row) const;
    QSize imageSize(int row) const { return sizes_.value({row, maxSide_}); }
    bool failed(int row) const { return failed_.contains({row, maxSide_}); }
signals:
    void previewSizeDiscovered(QSize size);
    void previewSlotsAvailable();
private:
    using PreviewRequest = QPair<int, int>;
    using PreviewKey = QPair<QString, int>;
    QStringList files_;
    QCache<PreviewKey, QImage> cache_{96*1024};
    mutable QHash<PreviewRequest, QFuture<QImage>> pending_;
    QSet<PreviewRequest> failed_;
    QHash<PreviewRequest, QSize> sizes_;
    mutable bool throttled_ = false;
    mutable QThreadPool pool_;
    int generation_ = 0, maxSide_ = 384;
};
class ImageDelegate : public QStyledItemDelegate {
public:
    ImageDelegate(ImageListModel *model, QObject *parent) : QStyledItemDelegate(parent), model_(model) {}
    bool continuous = false;
    static int continuousHeight(int width, QSize image);
    QSize sizeHint(const QStyleOptionViewItem &, const QModelIndex &) const override;
    void paint(QPainter *, const QStyleOptionViewItem &, const QModelIndex &) const override;
private:
    ImageListModel *model_;
};
