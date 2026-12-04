#pragma once
#include <QStringList>
#include <QImage>
#include <functional>
class Catalog {
public:
    bool open(const QString &path);
    bool prepare(const QString &path);
    static bool canOpen(const QString &path);
    QStringList scan(const std::function<bool()> &canceled = {}) const;
    void applyScan(QStringList files);
    const QStringList &files() const { return files_; }
    int current() const { return current_; }
    void select(int index);
    void step(int delta);
    QString currentPath() const;
    QString directory() const { return directory_; }
    QString error() const { return error_; }
private:
    QStringList files_;
    QString directory_, error_;
    int current_ = -1;
};
QImage readImage(const QString &path, QString *error = nullptr, int maxSide = 0);
