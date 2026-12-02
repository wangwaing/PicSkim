#include "macassociations.h"

#import <AppKit/AppKit.h>
#import <CoreServices/CoreServices.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

#include <QApplication>
#include <QCheckBox>
#include <QLabel>
#include <QPointer>
#include <QPushButton>
#include <QSettings>
#include <QVBoxLayout>
#include <functional>

namespace {
constexpr auto associationKey = "mac/registerCommonImages";

NSURL *writableBundleURL() {
    NSURL *url = NSBundle.mainBundle.bundleURL.URLByResolvingSymlinksInPath;
    NSNumber *readOnly = nil;
    NSNumber *writable = nil;
    if ([url.path containsString:@"/AppTranslocation/"] ||
        ![url getResourceValue:&readOnly forKey:NSURLVolumeIsReadOnlyKey error:nil] ||
        ![url.URLByDeletingLastPathComponent getResourceValue:&writable forKey:NSURLIsWritableKey error:nil] ||
        readOnly.boolValue || !writable.boolValue)
        return nil;
    return url;
}

NSArray<UTType *> *documentTypes() {
    NSMutableArray<UTType *> *types = [NSMutableArray array];
    for (NSDictionary *document in [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleDocumentTypes"]) {
        for (NSString *identifier in document[@"LSItemContentTypes"]) {
            UTType *type = [UTType typeWithIdentifier:identifier];
            if (type && ![types containsObject:type])
                [types addObject:type];
        }
    }
    return types;
}

bool isDefaultFor(NSURL *app, UTType *type) {
    NSURL *handler = [NSWorkspace.sharedWorkspace URLForApplicationToOpenContentType:type];
    return [handler.URLByResolvingSymlinksInPath isEqual:app];
}

bool registerAssociation(NSURL *app) {
    // Launch Services has no modern replacement for explicit app registration.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    return LSRegisterURL((__bridge CFURLRef)app, true) == noErr;
#pragma clang diagnostic pop
}

using Refresh = std::function<void(const QString &)>;

void setDefaults(NSURL *app, NSArray<UTType *> *types, NSUInteger index, QPointer<QWidget> page, Refresh finish) {
    if (!page)
        return;
    while (index < types.count && isDefaultFor(app, types[index]))
        ++index;
    if (index == types.count) {
        finish("已向系统完成请求。");
        return;
    }

    UTType *type = types[index];
    [NSWorkspace.sharedWorkspace setDefaultApplicationAtURL:app toOpenContentType:type completionHandler:^(NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!page)
                return;
            if (error) {
                finish(QString("已停止更改。%1").arg(QString::fromNSString(error.localizedDescription)));
                return;
            }
            setDefaults(app, types, index + 1, page, finish);
        });
    }];
}
}

void MacAssociations::registerIfEnabled() {
    if (QSettings().value(associationKey, true).toBool()) {
        NSURL *app = writableBundleURL();
        if (app && ([app.path hasPrefix:@"/Applications/"] ||
                    [app.path hasPrefix:[NSHomeDirectory() stringByAppendingPathComponent:@"Applications/"]]))
            registerAssociation(app);
    }
}

QWidget *MacAssociations::createPage() {
    auto *page = new QWidget;
    auto *layout = new QVBoxLayout(page);
    auto *associate = new QCheckBox("关联常用图片类型", page);
    associate->setChecked(QSettings().value(associationKey, true).toBool());
    layout->addWidget(associate);

    auto *hint = new QLabel("开启后向 Finder 登记打开方式。关闭后停止主动登记，现有候选和默认应用由 macOS 管理。", page);
    hint->setWordWrap(true);
    layout->addWidget(hint);
    auto *formats = new QLabel("JPEG、PNG、GIF、BMP、TIFF、WebP、HEIC／HEIF、AVIF、ICO、SVG", page);
    formats->setWordWrap(true);
    layout->addWidget(formats);

    auto *button = new QPushButton("设为默认看图应用…", page);
    layout->addWidget(button, 0, Qt::AlignLeft);
    auto *status = new QLabel(page);
    status->setWordWrap(true);
    layout->addWidget(status);
    layout->addStretch();

    NSURL *app = writableBundleURL();
    NSArray<UTType *> *types = documentTypes();
    auto refresh = [app, types, status](const QString &message = {}) {
        if (!app) {
            status->setText("请先将影见拖到「应用程序」后再更改系统设置。");
            return;
        }
        NSUInteger count = 0;
        for (UTType *type in types)
            count += isDefaultFor(app, type);
        const QString state = QString("系统当前将影见设为 %1 / %2 项图片类型的默认应用。").arg(count).arg(types.count);
        status->setText(message.isEmpty() ? state : message + "\n" + state);
    };
    auto updateControls = [app, types, associate, button] {
        button->setEnabled(app && associate->isChecked() && types.count > 0);
    };

    QObject::connect(associate, &QCheckBox::toggled, page, [app, refresh, updateControls](bool enabled) {
        QSettings().setValue(associationKey, enabled);
        QString message;
        if (enabled && app)
            message = registerAssociation(app) ? "已向 macOS 登记打开方式。" : "macOS 未能重新登记打开方式。";
        refresh(message);
        updateControls();
    });
    QObject::connect(button, &QPushButton::clicked, page, [=] {
        if (!registerAssociation(app)) {
            refresh("macOS 未能登记此应用，无法更改默认打开方式。");
            return;
        }
        associate->setEnabled(false);
        button->setEnabled(false);
        status->setText("正在请求 macOS 更改默认应用。系统可能要求确认。");
        setDefaults(app, types, 0, page, [=](const QString &message) {
            associate->setEnabled(true);
            updateControls();
            refresh(message);
        });
    });
    QObject::connect(qApp, &QApplication::applicationStateChanged, page, [associate, refresh](Qt::ApplicationState state) {
        if (state == Qt::ApplicationActive && associate->isEnabled())
            refresh();
    });
    refresh();
    updateControls();
    return page;
}
