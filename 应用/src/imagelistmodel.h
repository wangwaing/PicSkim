#pragma once
#include <QAbstractListModel>
#include <QCache>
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
    QSize imageSize(int row) const { return sizes_.value(row); }
    bool failed(int row) const { return failed_.contains(row); }
private:
    QStringList files_;
    mutable QCache<int,QImage> cache_{96*1024};
    mutable QSet<int> pending_, failed_;
    mutable QHash<int, QSize> sizes_;
    mutable QThreadPool pool_;
    int generation_ = 0, maxSide_ = 384;
};
class ImageDelegate : public QStyledItemDelegate {
public:
    ImageDelegate(ImageListModel *model, QObject *parent) : QStyledItemDelegate(parent), model_(model) {}
    bool continuous = false;
    QSize sizeHint(const QStyleOptionViewItem &, const QModelIndex &) const override;
    void paint(QPainter *, const QStyleOptionViewItem &, const QModelIndex &) const override;
private:
    ImageListModel *model_;
};
