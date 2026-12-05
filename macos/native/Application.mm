#import "Viewer.h"
#import "Images.h"
#import <Sparkle/Sparkle.h>
#import <CoreServices/CoreServices.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

static NSString *const keepRunning = @"mac/keepRunningInDock";
static NSString *const registerImages = @"mac/registerCommonImages";

static void PSMigratePreferences() {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSUserDefaults *legacy = [[NSUserDefaults alloc] initWithSuiteName:@"com.lightviewlocal.LightView"];
    NSDictionary *domain = [legacy persistentDomainForName:@"com.lightviewlocal.LightView"];
    for (NSString *key in @[keepRunning, registerImages]) {
        if ([defaults objectForKey:key]) continue;
        id value = domain[key] ?: domain[[key stringByReplacingOccurrencesOfString:@"/" withString:@"."]];
        NSDictionary *group = domain[@"mac"];
        if (!value && [group isKindOfClass:NSDictionary.class])
            value = group[[key lastPathComponent]];
        if ([value isKindOfClass:NSNumber.class] || [value isKindOfClass:NSString.class])
            [defaults setBool:[value boolValue] forKey:key];
    }
    [defaults registerDefaults:@{keepRunning:@YES,registerImages:@YES}];
}

static NSURL *PSWritableApplication() {
    NSURL *app = NSBundle.mainBundle.bundleURL.URLByResolvingSymlinksInPath;
    NSNumber *readOnly=nil, *writable=nil;
    if ([app.path containsString:@"/AppTranslocation/"] ||
        ![app getResourceValue:&readOnly forKey:NSURLVolumeIsReadOnlyKey error:nil] ||
        ![app.URLByDeletingLastPathComponent getResourceValue:&writable forKey:NSURLIsWritableKey error:nil] ||
        readOnly.boolValue || !writable.boolValue) return nil;
    return app;
}

static NSArray<UTType *> *PSDocumentTypes() {
    NSMutableArray *types = [NSMutableArray array];
    for (NSDictionary *document in [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleDocumentTypes"])
        for (NSString *name in document[@"LSItemContentTypes"]) {
            UTType *type = [UTType typeWithIdentifier:name];
            if (type) [types addObject:type];
        }
    return types;
}
static BOOL PSRegister(NSURL *app) {
    if (!app) return NO;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    return LSRegisterURL((__bridge CFURLRef)app, true) == noErr;
#pragma clang diagnostic pop
}
static BOOL PSIsDefault(NSURL *app, UTType *type) {
    return [[NSWorkspace.sharedWorkspace URLForApplicationToOpenContentType:type].URLByResolvingSymlinksInPath isEqual:app];
}

@interface PSApplication : NSObject <NSApplicationDelegate, SPUUpdaterDelegate, NSMenuItemValidation>
@end
@implementation PSApplication {
    PSViewer *_viewer;
    SPUStandardUpdaterController *_update;
    NSWindow *_settings;
    NSTabView *_tabs;
    NSButton *_defaultButton, *_association, *_autoUpdate;
    NSTextField *_associationNote, *_updateNote;
    BOOL _startedUpdating, _changingDefaults, _receivedOpen;
    NSString *_readyVersion;
}
- (NSMenuItem *)item:(NSString *)title action:(SEL)action key:(NSString *)key target:(id)target inMenu:(NSMenu *)menu {
    NSMenuItem *item = [menu addItemWithTitle:title action:action keyEquivalent:key];
    item.target = target;
    return item;
}
- (NSMenu *)addMenu:(NSString *)title {
    NSMenuItem *item = [NSApp.mainMenu addItemWithTitle:title action:nil keyEquivalent:@""];
    item.submenu = [[NSMenu alloc] initWithTitle:title];
    return item.submenu;
}
- (void)makeMenus {
    NSApp.mainMenu = [[NSMenu alloc] initWithTitle:@""];
    NSMenu *app = [self addMenu:@"影见 PicSkim"];
    [self item:@"关于影见 PicSkim" action:@selector(showAbout:) key:@"" target:self inMenu:app];
    [self item:@"设置…" action:@selector(showSettings:) key:@"," target:self inMenu:app];
    [self item:@"检查更新…" action:@selector(checkForUpdates:) key:@"" target:self inMenu:app];
    [app addItem:NSMenuItem.separatorItem];
    [self item:@"隐藏影见" action:@selector(hide:) key:@"h" target:NSApp inMenu:app];
    [self item:@"退出影见" action:@selector(terminate:) key:@"q" target:NSApp inMenu:app];
    NSMenu *file = [self addMenu:@"文件"];
    [self item:@"打开图片…" action:@selector(chooseImage:) key:@"o" target:_viewer inMenu:file];
    [self item:@"打开文件夹…" action:@selector(chooseFolder:) key:@"O" target:_viewer inMenu:file].keyEquivalentModifierMask=NSEventModifierFlagCommand|NSEventModifierFlagShift;
    [self item:@"在文件夹中显示" action:@selector(reveal:) key:@"" target:_viewer inMenu:file];
    [self item:@"关闭窗口" action:@selector(closeActiveWindow:) key:@"w" target:self inMenu:file];
    NSMenu *view = [self addMenu:@"查看"];
    NSMenuItem *modes = [view addItemWithTitle:@"浏览模式" action:nil keyEquivalent:@""];
    modes.submenu = [[NSMenu alloc] initWithTitle:@"浏览模式"];
    NSArray *names = @[@"缩略图",@"单张",@"连续浏览"];
    for (NSInteger tag=0; tag<3; ++tag)
        [self item:names[tag] action:@selector(chooseMode:) key:tag==0 ? @"2" : @"" target:_viewer inMenu:modes.submenu].tag = tag;
    unichar left=NSLeftArrowFunctionKey,right=NSRightArrowFunctionKey;
    [self item:@"上一张" action:@selector(previous:) key:[NSString stringWithCharacters:&left length:1]
         target:_viewer inMenu:view].keyEquivalentModifierMask=0;
    [self item:@"下一张" action:@selector(next:) key:[NSString stringWithCharacters:&right length:1]
         target:_viewer inMenu:view].keyEquivalentModifierMask=0;
    [view addItem:NSMenuItem.separatorItem];
    [self item:@"放大" action:@selector(zoomIn:) key:@"=" target:_viewer inMenu:view];
    [self item:@"缩小" action:@selector(zoomOut:) key:@"-" target:_viewer inMenu:view];
    [self item:@"适配" action:@selector(fit:) key:@"0" target:_viewer inMenu:view];
    [self item:@"原始大小" action:@selector(actualSize:) key:@"1" target:_viewer inMenu:view];
    [self item:@"旋转" action:@selector(rotate:) key:@"r" target:_viewer inMenu:view];
    [self item:@"置顶" action:@selector(togglePin:) key:@"" target:_viewer inMenu:view];
    [self item:@"全屏" action:@selector(toggleFullScreen:) key:@"F" target:_viewer inMenu:view].keyEquivalentModifierMask=NSEventModifierFlagCommand|NSEventModifierFlagShift;
    NSMenu *window = [self addMenu:@"窗口"];
    NSApp.windowsMenu = window;
    [self item:@"最小化" action:@selector(performMiniaturize:) key:@"m" target:nil inMenu:window];
    NSMenu *help = [self addMenu:@"帮助"];
    [self item:@"检查更新…" action:@selector(checkForUpdates:) key:@"" target:self inMenu:help];
    [self item:@"在 GitHub 查看影见 PicSkim" action:@selector(openProject:) key:@"" target:self inMenu:help];
}
- (void)applicationWillFinishLaunching:(NSNotification *)notification {
    PSMigratePreferences();
    _viewer = [PSViewer new];
    [self makeMenus];
}
- (NSWindow *)windowToClose {
    NSWindow *window = NSApp.keyWindow ?: NSApp.mainWindow;
    if (window.visible) return window;
    if (_settings.visible) return _settings;
    return _viewer.window.visible ? _viewer.window : nil;
}
- (void)closeActiveWindow:(id)sender { [[self windowToClose] performClose:sender]; }
- (BOOL)validateMenuItem:(NSMenuItem *)item {
    if (item.action==@selector(closeActiveWindow:)) return ([self windowToClose].styleMask&NSWindowStyleMaskClosable)!=0;
    return YES;
}
- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    if (!_receivedOpen) {
        NSURL *input = nil;
        NSArray *arguments = NSProcessInfo.processInfo.arguments;
        if (arguments.count>1 && ![arguments[1] hasPrefix:@"-"])
            input = [NSURL fileURLWithPath:arguments[1]];
        if (input && PSCanOpen(input)) [_viewer openURL:input]; else [_viewer show];
    }
    NSURL *app = PSWritableApplication();
    if ([NSUserDefaults.standardUserDefaults boolForKey:registerImages] && app &&
        ([app.path hasPrefix:@"/Applications/"] || [app.path hasPrefix:[NSHomeDirectory() stringByAppendingPathComponent:@"Applications/"]]))
        PSRegister(app);
    if (app) {
        _update = [[SPUStandardUpdaterController alloc] initWithStartingUpdater:NO updaterDelegate:self userDriverDelegate:nil];
        NSError *error = nil;
        _startedUpdating = [_update.updater startUpdater:&error];
        if (!_startedUpdating) NSLog(@"PicSkim updater: %@",error.localizedDescription);
    }
}
- (void)application:(NSApplication *)app openURLs:(NSArray<NSURL *> *)urls {
    for (NSURL *url in urls) {
        if (!PSCanOpen(url)) continue;
        _receivedOpen = YES;
        [_viewer openURL:url];
        break;
    }
}
- (BOOL)applicationShouldHandleReopen:(NSApplication *)app hasVisibleWindows:(BOOL)visible {
    if (!visible) {
        if (_viewer.window.miniaturized) [_viewer.window deminiaturize:nil];
        else [_viewer showChooser:NO];
    }
    return NO;
}
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)app {
    return ![NSUserDefaults.standardUserDefaults boolForKey:keepRunning];
}
- (void)applicationWillTerminate:(NSNotification *)notification {
    if (_viewer.window.visible) [_viewer.window saveFrameUsingName:@"Viewer"];
}
- (void)applicationDidBecomeActive:(NSNotification *)notification {
    [self updateAssociationMessage:nil];
}
- (NSTextField *)note:(NSString *)text {
    NSTextField *label = [NSTextField wrappingLabelWithString:text];
    [label.widthAnchor constraintLessThanOrEqualToConstant:435].active = YES;
    label.textColor = NSColor.secondaryLabelColor;
    return label;
}
- (void)addTab:(NSString *)name views:(NSArray<NSView *> *)views {
    NSTabViewItem *item = [[NSTabViewItem alloc] initWithIdentifier:name];
    item.label = name;
    NSView *page = [NSView new];
    NSStackView *stack = [NSStackView stackViewWithViews:views];
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.alignment = NSLayoutAttributeLeading;
    stack.spacing = 12;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [page addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[[stack.leadingAnchor constraintEqualToAnchor:page.leadingAnchor constant:15],
        [stack.topAnchor constraintEqualToAnchor:page.topAnchor constant:15],
        [stack.trailingAnchor constraintLessThanOrEqualToAnchor:page.trailingAnchor constant:-15]]];
    item.view = page;
    [_tabs addTabViewItem:item];
}
- (void)makeSettings {
    _settings = [[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,510,310)
        styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskFullSizeContentView
        backing:NSBackingStoreBuffered defer:NO];
    _settings.title = @"影见 PicSkim 设置";
    _settings.releasedWhenClosed = NO;
    _settings.titlebarAppearsTransparent = YES;
    _settings.titlebarSeparatorStyle = NSTitlebarSeparatorStyleNone;
    _settings.opaque = NO;
    _settings.backgroundColor = NSColor.clearColor;
    NSGlassEffectView *glass = [[NSGlassEffectView alloc] initWithFrame:_settings.contentView.bounds];
    NSView *body = [[NSView alloc] initWithFrame:glass.bounds];
    glass.contentView = body;
    _settings.contentView = glass;
    _tabs = [[NSTabView alloc] initWithFrame:NSInsetRect(body.bounds,14,13)];
    NSRect frame=_tabs.frame; frame.size.height-=30; _tabs.frame=frame;
    _tabs.autoresizingMask = NSViewWidthSizable|NSViewHeightSizable;
    [body addSubview:_tabs];
    NSButton *stay = [NSButton checkboxWithTitle:@"关闭窗口后在 Dock 保持运行" target:self action:@selector(changeKeepRunning:)];
    stay.state = [NSUserDefaults.standardUserDefaults boolForKey:keepRunning] ? NSControlStateValueOn : NSControlStateValueOff;
    [self addTab:@"通用" views:@[stay,[self note:@"开启后，点击 Dock 图标可重新打开。按 ⌘Q 可彻底退出影见。"]]];
    _association = [NSButton checkboxWithTitle:@"关联常用图片类型" target:self action:@selector(changeAssociation:)];
    _association.state = [NSUserDefaults.standardUserDefaults boolForKey:registerImages] ? NSControlStateValueOn : NSControlStateValueOff;
    _defaultButton = [NSButton buttonWithTitle:@"设为默认看图应用…" target:self action:@selector(beginSetDefaults:)];
    _associationNote = [self note:@""];
    [self addTab:@"文件关联" views:@[_association,
        [self note:@"开启后向 Finder 登记打开方式。已有候选和默认应用由 macOS 管理。"],
        [self note:@"JPEG、PNG、GIF、BMP、TIFF、WebP、HEIC／HEIF、AVIF、ICO、SVG"],_defaultButton,_associationNote]];
    _autoUpdate = [NSButton checkboxWithTitle:@"自动下载新版并安装替换旧版" target:self action:@selector(changeAutomaticUpdate:)];
    _updateNote = [self note:@""];
    [self addTab:@"更新" views:@[_autoUpdate,_updateNote,[NSButton buttonWithTitle:@"检查更新…" target:self action:@selector(checkForUpdates:)]]];
    NSTextField *name = [NSTextField labelWithString:@"影见 PicSkim"];
    name.font = [NSFont systemFontOfSize:19 weight:NSFontWeightSemibold];
    NSString *version = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
    [self addTab:@"关于" views:@[name,[self note:[@"当前版本 " stringByAppendingString:version ?: @""]],
        [NSButton buttonWithTitle:@"在 GitHub 查看影见 PicSkim" target:self action:@selector(openProject:)]]];
    [_settings center];
}
- (void)showSettings:(id)sender {
    if (!_settings) [self makeSettings];
    [self updateSettings];
    [_settings makeKeyAndOrderFront:nil];
}
- (void)showAbout:(id)sender { [self showSettings:sender]; [_tabs selectLastTabViewItem:nil]; }
- (void)openProject:(id)sender { [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"https://github.com/wangwaing/PicSkim"]]; }
- (void)changeKeepRunning:(NSButton *)button { [NSUserDefaults.standardUserDefaults setBool:button.state==NSControlStateValueOn forKey:keepRunning]; }
- (void)changeAssociation:(NSButton *)button {
    [NSUserDefaults.standardUserDefaults setBool:button.state==NSControlStateValueOn forKey:registerImages];
    [self updateAssociationMessage:button.state==NSControlStateValueOn && PSRegister(PSWritableApplication()) ? @"已向 macOS 登记打开方式。" : nil];
}
- (void)updateAssociationMessage:(NSString *)message {
    if (!_associationNote || _changingDefaults) return;
    NSURL *app = PSWritableApplication();
    NSArray *types = PSDocumentTypes();
    _defaultButton.enabled = app && types.count && _association.state==NSControlStateValueOn;
    if (!app) { _associationNote.stringValue = @"请先将影见拖到「应用程序」后再更改系统设置。"; return; }
    NSUInteger count = 0;
    for (UTType *type in types) count += PSIsDefault(app,type);
    NSString *status = [NSString stringWithFormat:@"系统当前将影见设为 %lu / %lu 项图片类型的默认应用。",(unsigned long)count,(unsigned long)types.count];
    _associationNote.stringValue = message ? [NSString stringWithFormat:@"%@\n%@",message,status] : status;
}
- (void)beginSetDefaults:(id)sender {
    NSURL *app = PSWritableApplication();
    if (!app || !PSRegister(app)) { [self updateAssociationMessage:@"macOS 未能登记此应用。"]; return; }
    _changingDefaults = YES;
    _defaultButton.enabled = NO;
    _association.enabled = NO;
    _associationNote.stringValue = @"正在请求 macOS 更改默认应用。系统可能要求确认。";
    [self setDefaults:PSDocumentTypes() index:0 app:app];
}
- (void)setDefaults:(NSArray<UTType *> *)types index:(NSUInteger)index app:(NSURL *)app {
    while (index<types.count && PSIsDefault(app,types[index])) ++index;
    if (index==types.count) { [self finishDefaults:@"已向系统完成请求。"]; return; }
    [NSWorkspace.sharedWorkspace setDefaultApplicationAtURL:app toOpenContentType:types[index] completionHandler:^(NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (error) [self finishDefaults:error.localizedDescription];
            else [self setDefaults:types index:index+1 app:app];
        });
    }];
}
- (void)finishDefaults:(NSString *)message {
    _association.enabled = YES;
    _changingDefaults = NO;
    [self updateAssociationMessage:message];
}
- (void)updateSettings {
    [self updateAssociationMessage:nil];
    _autoUpdate.enabled = _startedUpdating && PSWritableApplication();
    _autoUpdate.state = _update.updater.automaticallyDownloadsUpdates ? NSControlStateValueOn : NSControlStateValueOff;
    _updateNote.stringValue = _readyVersion ? [NSString stringWithFormat:@"新版 %@ 将在退出时安装。",_readyVersion]
        : _autoUpdate.enabled ? @"开启后，已下载的新版本会在退出应用时安装。" : @"将应用移到「应用程序」后即可启用自动更新。";
}
- (void)changeAutomaticUpdate:(NSButton *)button { _update.updater.automaticallyDownloadsUpdates = button.state==NSControlStateValueOn; }
- (void)checkForUpdates:(id)sender {
    if (PSWritableApplication() && _startedUpdating && _update.updater.canCheckForUpdates) {
        [_update checkForUpdates:sender]; return;
    }
    NSAlert *alert = [NSAlert new];
    alert.messageText = @"检查更新";
    alert.informativeText = PSWritableApplication() ? @"更新服务暂不可用 或已有检查正在进行，请稍后重试。"
                                                    : @"请先将 PicSkim 拖到「应用程序」再检查更新。";
    [alert runModal];
}
- (BOOL)updater:(SPUUpdater *)updater willInstallUpdateOnQuit:(SUAppcastItem *)item
    immediateInstallationBlock:(void (^)(void))block {
    _readyVersion = item.displayVersionString;
    [_viewer showNotice:[NSString stringWithFormat:@"新版 %@ 已就绪，将在退出影见时安装。",_readyVersion]];
    [self updateSettings];
    return NO;
}
@end

int main(int argc, char **argv) {
    @autoreleasepool {
        NSApplication *app = NSApplication.sharedApplication;
        [app setActivationPolicy:NSApplicationActivationPolicyRegular];
        __attribute__((objc_precise_lifetime)) PSApplication *delegate = [PSApplication new];
        app.delegate = delegate;
        [app run];
    }
    return 0;
}
