#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <NaturalLanguage/NaturalLanguage.h>
#import <objc/runtime.h>
#import <mach-o/dyld.h>
#import <dlfcn.h>
#import <stdatomic.h>
#import "HIPlusPrefs.h"
#import "HIPlusOpenAIClient.h"

#pragma mark - 私有/前向声明（避免不同 iOS SDK 私有头差异）

@interface PSSpecifier : NSObject
@property (nonatomic, strong) NSArray *values;
@property (nonatomic, strong) NSDictionary *titleDictionary;
+ (instancetype)groupSpecifierWithName:(NSString *)name;
+ (instancetype)preferenceSpecifierNamed:(NSString *)title
                                  target:(id)target
                                     set:(SEL)setter
                                     get:(SEL)getter
                                  detail:(Class)detail
                                    cell:(NSInteger)cellType
                                    edit:(Class)edit;
- (void)setProperty:(id)value forKey:(NSString *)key;
- (id)propertyForKey:(NSString *)key;
- (void)setValues:(NSArray *)values titles:(NSArray *)titles;
- (void)setButtonAction:(SEL)action;
@end

@interface PSListController : UIViewController
- (NSMutableArray *)specifiers;
- (void)reloadSpecifiers;
@end

// 原版 HammerIt 悬浮球类（混淆类名在运行时动态发现）
@interface HIPlusBallController : NSObject
@property (nonatomic, strong) UIWindow *hammerItButtonWindow;
@property (nonatomic, strong) UIView *buttonView;
- (void)showHIButtonWindow;
- (void)hideHIButtonWindow;
- (void)showHIButtonWindowWhenSetting;
- (void)hideHIButtonWindowWhenSetting;
- (void)doHammerItOperation:(id)sender;
- (void)doTranslateOperation:(id)sender;
- (void)updateFrame;
- (void)_updateFrame;
- (void)updateOrientation;
- (void)OCRImage:(UIImage *)image isTranslate:(BOOL)isTranslate isFullscreen:(BOOL)isFullscreen;
@end

@interface HammerItCCInterface : NSObject
+ (void)OCRImage:(UIImage *)image isTranslate:(BOOL)isTranslate isFullscreen:(BOOL)isFullscreen replace:(BOOL)replace rootViewController:(UIViewController *)rootVC;
+ (void)OCRImage:(UIImage *)image isTranslate:(BOOL)isTranslate isFullscreen:(BOOL)isFullscreen replace:(BOOL)replace;
+ (void)hammerText:(NSString *)text isTranslate:(BOOL)isTranslate themeMode:(NSInteger)themeMode replace:(BOOL)replace rootViewController:(UIViewController *)rootVC;
+ (void)hammerText:(NSString *)text isTranslate:(BOOL)isTranslate isFullscreen:(BOOL)isFullscreen;
+ (void)hammerText:(NSString *)text isTranslate:(BOOL)isTranslate;
@end

@interface HammerItSnapperInterface : NSObject
+ (void)OCRImage:(UIImage *)image isTranslate:(BOOL)isTranslate isFullscreen:(BOOL)isFullscreen;
+ (void)hammerText:(NSString *)text isTranslate:(BOOL)isTranslate;
@end

@interface HIPlusToastProxy : NSObject
+ (instancetype)shareInstance;
- (void)makeToast:(NSString *)msg duration:(NSTimeInterval)duration;
@end

// 原版 HammerIt 翻译面板控制器（混淆类名在运行时动态发现）
@interface HIPlusTranslateVC : UIViewController
@property (nonatomic, copy) NSString *originString;
@property (nonatomic, copy) NSString *resultString;
@property (nonatomic, assign) NSInteger translateService;
@property (nonatomic, copy) NSString *firstLanguage;
@property (nonatomic, copy) NSString *secondLanguage;
@property (nonatomic, copy) NSString *fromLanguage;
@property (nonatomic, copy) NSString *toLanguage;
@property (nonatomic, strong) UITextView *originView;
@property (nonatomic, strong) UITextView *resultView;
@property (nonatomic, strong) UIButton *btnTranslateServices;
- (void)doTranslateServices:(id)sender;
- (void)doSwitchServices:(id)sender;
- (void)googleApiTranslate:(id)text from:(id)from to:(id)to;
@end

@interface HIPasteboardStorage : NSObject
- (void)fetchPBChanges;
@end

@interface HITranslateSettingListController : PSListController
@end

@interface HIBallSettingListController : PSListController
@end

#pragma mark - iOS 16 悬浮球辅助：活跃 WindowScene 与透明防阻塞根控制器

static UIWindowScene *HIPlusFindActiveWindowScene(void) {
    if (@available(iOS 13.0, *)) {
        UIWindowScene *fallback = nil;
        for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) continue;
            UIWindowScene *ws = (UIWindowScene *)scene;
            if (ws.activationState == UISceneActivationStateForegroundActive) {
                return ws;
            }
            if (!fallback && ws.activationState == UISceneActivationStateForegroundInactive) {
                fallback = ws;
            }
        }
        return fallback;
    }
    return nil;
}

static BOOL HIPlusIsSpringBoardProcess(void) {
    static BOOL isSB = NO;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSString *bid = [NSBundle mainBundle].bundleIdentifier;
        isSB = [bid isEqualToString:@"com.apple.springboard"];
    });
    return isSB;
}

/// 在展示悬浮球前修补活跃 UIWindowScene 与安全 windowLevel（不覆写原版 rootViewController 避免遮挡手势）
static void HIPlusSanitizeBallWindow(HIPlusBallController *ctrl) {
    if (!ctrl || ![ctrl respondsToSelector:@selector(hammerItButtonWindow)]) return;
    UIWindow *win = ctrl.hammerItButtonWindow;
    if (!win || ![win isKindOfClass:[UIWindow class]]) return;

    if (@available(iOS 13.0, *)) {
        UIWindowScene *activeScene = HIPlusFindActiveWindowScene();
        if (activeScene && win.windowScene != activeScene) {
            win.windowScene = activeScene;
        }
    }
    // 防止过高窗口层级在 iOS 16 截断系统手势或锁屏交互导致冻结
    CGFloat maxSafeLevel = UIWindowLevelStatusBar + 50.0;
    if (win.windowLevel > maxSafeLevel || win.windowLevel < UIWindowLevelNormal) {
        win.windowLevel = maxSafeLevel;
    }
    win.userInteractionEnabled = YES;
}

#pragma mark - 翻译语言方向判断（复用原版第一/第二语言逻辑）

static NSString *HIPlusNormalizeLangPrefix(NSString *code) {
    if (!code.length) return @"";
    NSString *c = [[code lowercaseString] stringByReplacingOccurrencesOfString:@"_" withString:@"-"];
    if ([c hasPrefix:@"zh-hant"] || [c isEqualToString:@"zh-tw"] || [c isEqualToString:@"zh-hk"]) return @"zh-hant";
    if ([c hasPrefix:@"zh"]) return @"zh";
    NSArray *parts = [c componentsSeparatedByString:@"-"];
    return parts.firstObject ?: c;
}

static NSString *HIPlusResolveTargetLanguage(HIPlusTranslateVC *vc, NSString *text) {
    NSString *first = ([vc respondsToSelector:@selector(firstLanguage)] && vc.firstLanguage.length > 0) ? vc.firstLanguage : @"zh-Hans";
    NSString *second = ([vc respondsToSelector:@selector(secondLanguage)] && vc.secondLanguage.length > 0) ? vc.secondLanguage : @"en";

    if (text.length == 0) return first;

    NSString *detected = nil;
    if (@available(iOS 12.0, *)) {
        NLLanguageRecognizer *rec = [[NLLanguageRecognizer alloc] init];
        [rec processString:text];
        NLLanguage dominant = rec.dominantLanguage;
        if (dominant) {
            detected = (NSString *)dominant;
        }
    }

    if (detected.length > 0) {
        NSString *detNorm = HIPlusNormalizeLangPrefix(detected);
        NSString *firstNorm = HIPlusNormalizeLangPrefix(first);
        if ([detNorm isEqualToString:firstNorm]) {
            return second;
        }
        return first;
    }
    return first;
}

#pragma mark - Associated Objects Key

static const void *kHIPlusClientKey = &kHIPlusClientKey;
static const void *kHIPlusBallTokenKey = &kHIPlusBallTokenKey;
static const void *kHIPlusLastOpTimeKey = &kHIPlusLastOpTimeKey;
static const void *kHIPlusTestClientKey = &kHIPlusTestClientKey;
static const void *kHIPlusLastAITimeKey = &kHIPlusLastAITimeKey;
static const void *kHIPlusDidInitAIKey = &kHIPlusDidInitAIKey;

static HIPlusOpenAIClient *HIPlusClientForVC(id vc) {
    HIPlusOpenAIClient *client = objc_getAssociatedObject(vc, kHIPlusClientKey);
    if (!client) {
        client = [[HIPlusOpenAIClient alloc] init];
        objc_setAssociatedObject(vc, kHIPlusClientKey, client, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return client;
}

static void HIPlusUpdateServiceButtonTitle(HIPlusTranslateVC *vc, NSString *title) {
    if ([vc respondsToSelector:@selector(btnTranslateServices)] && vc.btnTranslateServices) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [vc.btnTranslateServices setTitle:title forState:UIControlStateNormal];
        });
    }
}

static void HIPlusRunAITranslate(HIPlusTranslateVC *vc) {
    NSString *origin = ([vc respondsToSelector:@selector(originString)] ? vc.originString : nil);
    if (origin.length == 0 && [vc respondsToSelector:@selector(originView)] && vc.originView) {
        origin = vc.originView.text;
    }
    if (origin.length == 0) {
        if ([vc respondsToSelector:@selector(resultView)] && vc.resultView) {
            vc.resultView.text = @"无可翻译文本";
        }
        return;
    }

    HIPlusPrefs *prefs = [HIPlusPrefs shared];
    [prefs reload];

    NSString *targetLang = HIPlusResolveTargetLanguage(vc, origin);
    if ([vc respondsToSelector:@selector(setToLanguage:)]) {
        vc.toLanguage = targetLang;
    }

    NSString *modelShort = prefs.aiModel.length > 0 ? prefs.aiModel : @"AI";
    if (modelShort.length > 14) {
        modelShort = [[modelShort substringToIndex:14] stringByAppendingString:@"..."];
    }
    HIPlusUpdateServiceButtonTitle(vc, [NSString stringWithFormat:@"AI · %@", modelShort]);

    if ([vc respondsToSelector:@selector(resultView)] && vc.resultView) {
        vc.resultView.text = @"AI 翻译中...";
    }

    __weak HIPlusTranslateVC *weakVC = vc;
    HIPlusOpenAIClient *client = HIPlusClientForVC(vc);
    [client translateText:origin
           targetLanguage:targetLang
                 onUpdate:^(NSString *visibleText, BOOL isThinking) {
        HIPlusTranslateVC *strongVC = weakVC;
        if (!strongVC) return;
        if (visibleText.length > 0) {
            if ([strongVC respondsToSelector:@selector(setResultString:)]) {
                strongVC.resultString = visibleText;
            }
            if ([strongVC respondsToSelector:@selector(resultView)] && strongVC.resultView) {
                strongVC.resultView.text = visibleText;
            }
        } else if (isThinking) {
            if ([strongVC respondsToSelector:@selector(resultView)] && strongVC.resultView) {
                strongVC.resultView.text = @"AI 思考中...";
            }
        }
    } onCompletion:^(NSString * _Nullable finalText, NSError * _Nullable error) {
        HIPlusTranslateVC *strongVC = weakVC;
        if (!strongVC) return;
        if (error) {
            NSString *errMsg = [NSString stringWithFormat:@"[AI 中转站异常]\n%@", error.localizedDescription ?: @"未知网络错误"];
            if ([strongVC respondsToSelector:@selector(resultView)] && strongVC.resultView) {
                strongVC.resultView.text = errMsg;
            }
            return;
        }
        if ([strongVC respondsToSelector:@selector(setResultString:)]) {
            strongVC.resultString = finalText ?: @"";
        }
        if ([strongVC respondsToSelector:@selector(resultView)] && strongVC.resultView) {
            strongVC.resultView.text = finalText ?: @"";
        }
    }];
}

#pragma mark - 1. iOS 16 悬浮球防卡死补丁

static void HIPlusRunAIOCR(UIImage *image, void (^onText)(NSString *text));

%group HIPlusBallGroup

%hook HIPlusBallController

- (void)showHIButtonWindow {
    HIPlusPrefs *prefs = [HIPlusPrefs shared];
    if (!prefs.ballFixEnabled) {
        %orig;
        return;
    }
    if (prefs.ballDisableInSpringBoard && HIPlusIsSpringBoardProcess()) {
        return;
    }
    void (^work)(void) = ^{
        HIPlusSanitizeBallWindow(self);
        %orig;

        // 挂防僵死保底自动隐藏 Watchdog，避免原版定时器异常导致悬浮球永久卡在屏幕上
        NSTimeInterval autoHide = [HIPlusPrefs shared].ballAutoHideSeconds;
        if (autoHide >= 2.0) {
            NSUInteger nextToken = [objc_getAssociatedObject(self, kHIPlusBallTokenKey) unsignedIntegerValue] + 1;
            objc_setAssociatedObject(self, kHIPlusBallTokenKey, @(nextToken), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            __weak HIPlusBallController *weakSelf = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(autoHide * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                HIPlusBallController *strongSelf = weakSelf;
                if (!strongSelf) return;
                NSUInteger curToken = [objc_getAssociatedObject(strongSelf, kHIPlusBallTokenKey) unsignedIntegerValue];
                if (curToken == nextToken && strongSelf.hammerItButtonWindow && !strongSelf.hammerItButtonWindow.hidden) {
                    [strongSelf hideHIButtonWindow];
                }
            });
        }
    };
    if ([NSThread isMainThread]) {
        work();
    } else {
        dispatch_async(dispatch_get_main_queue(), work);
    }
}

- (void)showHIButtonWindowWhenSetting {
    if (![HIPlusPrefs shared].ballFixEnabled) {
        %orig;
        return;
    }
    void (^work)(void) = ^{
        HIPlusSanitizeBallWindow(self);
        %orig;
    };
    if ([NSThread isMainThread]) {
        work();
    } else {
        dispatch_async(dispatch_get_main_queue(), work);
    }
}

- (void)hideHIButtonWindow {
    if (![HIPlusPrefs shared].ballFixEnabled) {
        %orig;
        return;
    }
    void (^work)(void) = ^{
        // 递增 token 取消旧 Watchdog
        NSUInteger nextToken = [objc_getAssociatedObject(self, kHIPlusBallTokenKey) unsignedIntegerValue] + 1;
        objc_setAssociatedObject(self, kHIPlusBallTokenKey, @(nextToken), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        %orig;
    };
    if ([NSThread isMainThread]) {
        work();
    } else {
        dispatch_async(dispatch_get_main_queue(), work);
    }
}

- (void)hideHIButtonWindowWhenSetting {
    if (![HIPlusPrefs shared].ballFixEnabled) {
        %orig;
        return;
    }
    if ([NSThread isMainThread]) {
        %orig;
    } else {
        dispatch_async(dispatch_get_main_queue(), ^{ %orig; });
    }
}

- (void)updateFrame {
    if (![HIPlusPrefs shared].ballFixEnabled) {
        %orig;
        return;
    }
    if ([NSThread isMainThread]) {
        %orig;
    } else {
        dispatch_async(dispatch_get_main_queue(), ^{ %orig; });
    }
}

- (void)updateOrientation {
    if (![HIPlusPrefs shared].ballFixEnabled) {
        %orig;
        return;
    }
    if ([NSThread isMainThread]) {
        HIPlusSanitizeBallWindow(self);
        %orig;
    } else {
        dispatch_async(dispatch_get_main_queue(), ^{
            HIPlusSanitizeBallWindow(self);
            %orig;
        });
    }
}

- (void)doHammerItOperation:(id)sender {
    if (![HIPlusPrefs shared].ballFixEnabled) {
        %orig;
        return;
    }
    // 350ms 防连点重入锁，避免手势并发弹出双层界面导致屏幕触摸锁死
    NSTimeInterval now = CACurrentMediaTime();
    NSTimeInterval last = [objc_getAssociatedObject(self, kHIPlusLastOpTimeKey) doubleValue];
    if (now - last < 0.35) return;
    objc_setAssociatedObject(self, kHIPlusLastOpTimeKey, @(now), OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    void (^work)(void) = ^{
        HIPlusBallController *me = (HIPlusBallController *)self;
        if ([me hammerItButtonWindow]) {
            [me hammerItButtonWindow].hidden = YES;
        }
        %orig;
    };
    if ([NSThread isMainThread]) {
        work();
    } else {
        dispatch_async(dispatch_get_main_queue(), work);
    }
}

- (void)doTranslateOperation:(id)sender {
    if (![HIPlusPrefs shared].ballFixEnabled) {
        %orig;
        return;
    }
    NSTimeInterval now = CACurrentMediaTime();
    NSTimeInterval last = [objc_getAssociatedObject(self, kHIPlusLastOpTimeKey) doubleValue];
    if (now - last < 0.35) return;
    objc_setAssociatedObject(self, kHIPlusLastOpTimeKey, @(now), OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    void (^work)(void) = ^{
        HIPlusBallController *me = (HIPlusBallController *)self;
        if ([me hammerItButtonWindow]) {
            [me hammerItButtonWindow].hidden = YES;
        }
        %orig;
    };
    if ([NSThread isMainThread]) {
        work();
    } else {
        dispatch_async(dispatch_get_main_queue(), work);
    }
}

- (void)OCRImage:(UIImage *)image isTranslate:(BOOL)isTranslate isFullscreen:(BOOL)isFullscreen {
    HIPlusPrefs *prefs = [HIPlusPrefs shared];
    [prefs reload];
    if (!prefs.aiEnabled || !prefs.aiOCREnabled) {
        %orig;
        return;
    }
    HIPlusRunAIOCR(image, ^(NSString *text) {
        Class ccCls = objc_lookUpClass("HammerItCCInterface");
        if (ccCls && [ccCls respondsToSelector:@selector(hammerText:isTranslate:isFullscreen:)]) {
            [ccCls hammerText:text isTranslate:isTranslate isFullscreen:isFullscreen];
        }
    });
}

%end

%end

#pragma mark - 1.5 图片 OCR 多模态视觉中转站（控制中心 + Snapper 入口）

static HIPlusOpenAIClient *gHIPlusActiveOCRClient = nil;

static void HIPlusShowToast(NSString *msg, NSTimeInterval duration) {
    dispatch_async(dispatch_get_main_queue(), ^{
        Class toastCls = objc_lookUpClass("Toast");
        if (toastCls && [toastCls respondsToSelector:@selector(shareInstance)]) {
            id inst = [toastCls performSelector:@selector(shareInstance)];
            if (inst && [inst respondsToSelector:@selector(makeToast:duration:)]) {
                [(HIPlusToastProxy *)inst makeToast:msg duration:duration];
            }
        }
    });
}

static void HIPlusRunAIOCR(UIImage *image, void (^onText)(NSString *text)) {
    if (!image) return;
    HIPlusShowToast(@"AI 图片识别中...", 2.5);
    if (gHIPlusActiveOCRClient) {
        [gHIPlusActiveOCRClient cancel];
    }
    HIPlusOpenAIClient *client = [[HIPlusOpenAIClient alloc] init];
    gHIPlusActiveOCRClient = client;
    [client recognizeTextFromImage:image completion:^(NSString * _Nullable finalText, NSError * _Nullable error) {
        if (gHIPlusActiveOCRClient == client) {
            gHIPlusActiveOCRClient = nil;
        }
        if (error || finalText.length == 0) {
            NSString *errText = error.localizedDescription ?: @"图片未识别出文字";
            HIPlusShowToast([NSString stringWithFormat:@"AI OCR 失败：%@", errText], 3.5);
            return;
        }
        if (onText) {
            onText(finalText);
        }
    }];
}

%group HIPlusCCOCR5Group

%hook HammerItCCInterface

+ (void)OCRImage:(UIImage *)image isTranslate:(BOOL)isTranslate isFullscreen:(BOOL)isFullscreen replace:(BOOL)replace rootViewController:(UIViewController *)rootVC {
    HIPlusPrefs *prefs = [HIPlusPrefs shared];
    [prefs reload];
    if (!prefs.aiEnabled || !prefs.aiOCREnabled) {
        %orig;
        return;
    }
    HIPlusRunAIOCR(image, ^(NSString *text) {
        if (rootVC && [self respondsToSelector:@selector(hammerText:isTranslate:themeMode:replace:rootViewController:)]) {
            [self hammerText:text isTranslate:isTranslate themeMode:0 replace:replace rootViewController:rootVC];
        } else if ([self respondsToSelector:@selector(hammerText:isTranslate:isFullscreen:)]) {
            [self hammerText:text isTranslate:isTranslate isFullscreen:isFullscreen];
        } else if ([self respondsToSelector:@selector(hammerText:isTranslate:)]) {
            [self hammerText:text isTranslate:isTranslate];
        }
    });
}

%end

%end

%group HIPlusCCOCR4Group

%hook HammerItCCInterface

+ (void)OCRImage:(UIImage *)image isTranslate:(BOOL)isTranslate isFullscreen:(BOOL)isFullscreen replace:(BOOL)replace {
    HIPlusPrefs *prefs = [HIPlusPrefs shared];
    [prefs reload];
    if (!prefs.aiEnabled || !prefs.aiOCREnabled) {
        %orig;
        return;
    }
    HIPlusRunAIOCR(image, ^(NSString *text) {
        if ([self respondsToSelector:@selector(hammerText:isTranslate:isFullscreen:)]) {
            [self hammerText:text isTranslate:isTranslate isFullscreen:isFullscreen];
        } else if ([self respondsToSelector:@selector(hammerText:isTranslate:)]) {
            [self hammerText:text isTranslate:isTranslate];
        }
    });
}

%end

%end

%group HIPlusSnapperOCRGroup

%hook HammerItSnapperInterface

+ (void)OCRImage:(UIImage *)image isTranslate:(BOOL)isTranslate isFullscreen:(BOOL)isFullscreen {
    HIPlusPrefs *prefs = [HIPlusPrefs shared];
    [prefs reload];
    if (!prefs.aiEnabled || !prefs.aiOCREnabled) {
        %orig;
        return;
    }
    HIPlusRunAIOCR(image, ^(NSString *text) {
        if ([self respondsToSelector:@selector(hammerText:isTranslate:)]) {
            [self hammerText:text isTranslate:isTranslate];
        }
    });
}

%end

%end

#pragma mark - 2. iOS 16 剪贴板读取防重入死锁补丁

static atomic_bool gHIPlusFetchingPB = ATOMIC_VAR_INIT(false);
static NSTimeInterval gHIPlusLastPBTime = 0;

%group HIPlusPasteGroup

%hook HIPasteboardStorage

- (void)fetchPBChanges {
    HIPlusPrefs *prefs = [HIPlusPrefs shared];
    if (!prefs.ballFixEnabled || !prefs.ballPasteThrottle) {
        %orig;
        return;
    }
    NSTimeInterval now = CACurrentMediaTime();
    if (now - gHIPlusLastPBTime < 0.15) {
        return;
    }
    bool expected = false;
    if (!atomic_compare_exchange_strong(&gHIPlusFetchingPB, &expected, true)) {
        return;
    }
    gHIPlusLastPBTime = now;
    @try {
        %orig;
    } @finally {
        atomic_store(&gHIPlusFetchingPB, false);
    }
}

%end

%end

#pragma mark - 3. OpenAI 兼容中转站流式翻译服务注入

%group HIPlusTranslateGroup

%hook HIPlusTranslateVC

- (void)viewDidLoad {
    HIPlusPrefs *prefs = [HIPlusPrefs shared];
    [prefs reload];
    %orig;
    HIPlusTranslateVC *me = (HIPlusTranslateVC *)self;
    if (prefs.aiEnabled && (prefs.aiAsDefault || [me translateService] == kHIPlusServiceAI)) {
        [me setTranslateService:kHIPlusServiceAI];
        NSString *modelShort = prefs.aiModel.length > 0 ? prefs.aiModel : @"AI";
        if (modelShort.length > 14) {
            modelShort = [[modelShort substringToIndex:14] stringByAppendingString:@"..."];
        }
        HIPlusUpdateServiceButtonTitle(me, [NSString stringWithFormat:@"AI · %@", modelShort]);
        __weak HIPlusTranslateVC *weakSelf = me;
        dispatch_async(dispatch_get_main_queue(), ^{
            HIPlusTranslateVC *s = weakSelf;
            if (!s) return;
            NSTimeInterval lastRun = [objc_getAssociatedObject(s, kHIPlusLastAITimeKey) doubleValue];
            if (CACurrentMediaTime() - lastRun > 0.6 && [s translateService] == kHIPlusServiceAI) {
                objc_setAssociatedObject(s, kHIPlusLastAITimeKey, @(CACurrentMediaTime()), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                HIPlusRunAITranslate(s);
            }
        });
    }
}

- (void)viewDidDisappear:(BOOL)animated {
    HIPlusOpenAIClient *client = objc_getAssociatedObject(self, kHIPlusClientKey);
    if (client) {
        [client cancel];
    }
    %orig;
}

- (void)doTranslateServices:(id)sender {
    HIPlusPrefs *prefs = [HIPlusPrefs shared];
    [prefs reload];
    HIPlusTranslateVC *me = (HIPlusTranslateVC *)self;

    // 当用户直接点击界面上的“切换/翻译服务按钮”时，弹出清晰的全引擎菜单（含 AI 中转站 + 原版 4 引擎）
    if (prefs.aiEnabled && sender && [me respondsToSelector:@selector(btnTranslateServices)] && sender == [me btnTranslateServices]) {
        UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"切换翻译服务"
                                                                       message:[NSString stringWithFormat:@"当前 AI 模型：%@", prefs.aiModel]
                                                                preferredStyle:UIAlertControllerStyleActionSheet];
        __weak HIPlusTranslateVC *weakSelf = me;

        [sheet addAction:[UIAlertAction actionWithTitle:@"AI 中转站 (OpenAI)"
                                                  style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction * _Nonnull action) {
            HIPlusTranslateVC *s = weakSelf;
            if (!s) return;
            [s setTranslateService:kHIPlusServiceAI];
            objc_setAssociatedObject(s, kHIPlusLastAITimeKey, @(CACurrentMediaTime()), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            HIPlusRunAITranslate(s);
        }]];

        NSArray<NSArray *> *builtins = @[
            @[@"内置 DeepL", @0],
            @[@"百度 API", @1],
            @[@"内置 Google", @2],
            @[@"谷歌 API", @3],
        ];
        for (NSArray *item in builtins) {
            NSString *label = item[0];
            NSInteger svcId = [item[1] integerValue];
            [sheet addAction:[UIAlertAction actionWithTitle:label
                                                      style:UIAlertActionStyleDefault
                                                    handler:^(UIAlertAction * _Nonnull action) {
                HIPlusTranslateVC *s = weakSelf;
                if (!s) return;
                HIPlusOpenAIClient *c = objc_getAssociatedObject(s, kHIPlusClientKey);
                if (c) [c cancel];
                [s setTranslateService:svcId];
                HIPlusUpdateServiceButtonTitle(s, label);
                // 传 nil 走原版翻译执行分支（不再重复弹窗）
                [s doTranslateServices:nil];
            }]];
        }

        [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];

        // iPad 兼容 popover 锚点
        if (sheet.popoverPresentationController && [sender isKindOfClass:[UIView class]]) {
            UIView *v = (UIView *)sender;
            sheet.popoverPresentationController.sourceView = v;
            sheet.popoverPresentationController.sourceRect = v.bounds;
        }
        [me presentViewController:sheet animated:YES completion:nil];
        return;
    }

    // 首次进入翻译面板且开启“默认使用 AI 中转站”时，直接在前置拦截，杜绝原版引擎并发覆盖译文
    if (prefs.aiEnabled && prefs.aiAsDefault && !sender && !objc_getAssociatedObject(me, kHIPlusDidInitAIKey)) {
        objc_setAssociatedObject(me, kHIPlusDidInitAIKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [me setTranslateService:kHIPlusServiceAI];
        objc_setAssociatedObject(me, kHIPlusLastAITimeKey, @(CACurrentMediaTime()), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        HIPlusRunAITranslate(me);
        return;
    }

    // 自动触发翻译或切换为 AI 中转站时，直接拦截走流式 OpenAI 客户端
    if (prefs.aiEnabled && [me translateService] == kHIPlusServiceAI) {
        objc_setAssociatedObject(me, kHIPlusDidInitAIKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(me, kHIPlusLastAITimeKey, @(CACurrentMediaTime()), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        HIPlusRunAITranslate(me);
        return;
    }

    // 若用户关闭了 AI 开关但历史选中值仍为 99，自动安全回退到内置 Google (2)
    if (!prefs.aiEnabled && [me translateService] == kHIPlusServiceAI) {
        [me setTranslateService:2];
    }

    // 走原版引擎前先取消可能尚未结束的 AI 流式任务
    HIPlusOpenAIClient *c = objc_getAssociatedObject(me, kHIPlusClientKey);
    if (c) [c cancel];
    %orig;
}

%end

%end

#pragma mark - 4. 原版 HammerIt 设置页无缝增强（懒加载捕获 HammerItPrefs.bundle）

static PSSpecifier *HIPlusMakeGroup(NSString *title, NSString *footer) {
    PSSpecifier *spec = [objc_getClass("PSSpecifier") groupSpecifierWithName:title];
    if (footer.length > 0) {
        [spec setProperty:footer forKey:@"footerText"];
    }
    return spec;
}

static PSSpecifier *HIPlusMakeSwitch(id target, NSString *title, NSString *key, BOOL defaultVal) {
    PSSpecifier *spec = [objc_getClass("PSSpecifier") preferenceSpecifierNamed:title
                                                                         target:target
                                                                            set:@selector(hiPlus_setPrefValue:specifier:)
                                                                            get:@selector(hiPlus_getPrefValue:)
                                                                         detail:Nil
                                                                           cell:6 // PSSwitchCell
                                                                           edit:Nil];
    [spec setProperty:key forKey:@"key"];
    [spec setProperty:@(defaultVal) forKey:@"default"];
    return spec;
}

static PSSpecifier *HIPlusMakeTextField(id target, NSString *title, NSString *key, NSString *placeholder, BOOL secure) {
    PSSpecifier *spec = [objc_getClass("PSSpecifier") preferenceSpecifierNamed:title
                                                                         target:target
                                                                            set:@selector(hiPlus_setPrefValue:specifier:)
                                                                            get:@selector(hiPlus_getPrefValue:)
                                                                         detail:Nil
                                                                           cell:(secure ? 12 : 8) // PSSecureEditTextCell / PSEditTextCell
                                                                           edit:Nil];
    [spec setProperty:key forKey:@"key"];
    if (placeholder.length > 0) {
        [spec setProperty:placeholder forKey:@"placeholder"];
    }
    [spec setProperty:@YES forKey:@"noAutoCorrect"];
    return spec;
}

static PSSpecifier *HIPlusMakeButton(id target, NSString *title, SEL action) {
    PSSpecifier *spec = [objc_getClass("PSSpecifier") preferenceSpecifierNamed:title
                                                                         target:target
                                                                            set:NULL
                                                                            get:NULL
                                                                         detail:Nil
                                                                           cell:13 // PSButtonCell
                                                                           edit:Nil];
    if ([spec respondsToSelector:@selector(setButtonAction:)]) {
        [spec setButtonAction:action];
    }
    [spec setProperty:NSStringFromSelector(action) forKey:@"action"];
    return spec;
}

static void HIPlusShowAlert(UIViewController *vc, NSString *title, NSString *msg) {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:msg preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:nil]];
        [vc presentViewController:alert animated:YES completion:nil];
    });
}

%group HIPlusPrefsGroup

%hook HITranslateSettingListController

- (id)specifiers {
    id orig = %orig;
    if (!orig) return orig;
    NSMutableArray *specs = [orig isKindOfClass:[NSMutableArray class]] ? (NSMutableArray *)orig : [orig mutableCopy];

    // 1. 往原版“默认翻译服务”列表(4项)与“图片相关服务”列表(3项)注入 AI 中转站选项
    for (PSSpecifier *sp in specs) {
        if (![sp respondsToSelector:@selector(values)]) continue;
        NSArray *vals = sp.values;
        if (vals.count == 4 && [vals containsObject:@0] && [vals containsObject:@3] && ![vals containsObject:@(kHIPlusServiceAI)]) {
            NSMutableArray *newVals = [vals mutableCopy];
            [newVals addObject:@(kHIPlusServiceAI)];
            NSMutableArray *newTitles = [NSMutableArray array];
            NSDictionary *td = sp.titleDictionary;
            for (id v in vals) [newTitles addObject:(td[v] ?: [v description])];
            [newTitles addObject:@"AI 中转站 (OpenAI)"];
            [sp setValues:newVals titles:newTitles];
        } else if (vals.count == 3 && [vals containsObject:@0] && [vals containsObject:@2] && ![vals containsObject:@(kHIPlusServiceAI)]) {
            NSMutableArray *newVals = [vals mutableCopy];
            [newVals addObject:@(kHIPlusServiceAI)];
            NSMutableArray *newTitles = [NSMutableArray array];
            NSDictionary *td = sp.titleDictionary;
            for (id v in vals) [newTitles addObject:(td[v] ?: [v description])];
            [newTitles addObject:@"AI 中转站 (Vision OCR)"];
            [sp setValues:newVals titles:newTitles];
        }
    }

    // 2. 防止重复追加
    BOOL alreadyInjected = NO;
    for (PSSpecifier *sp in specs) {
        if ([[sp propertyForKey:@"hiPlusInjected"] boolValue]) {
            alreadyInjected = YES;
            break;
        }
    }
    if (!alreadyInjected) {
        PSSpecifier *grp = HIPlusMakeGroup(@"AI 中转站翻译与 OCR 设置（HammerItPlus）",
            @"支持 OpenAI 兼容协议中转站（文本流式翻译 + 多模态视觉图片 OCR）。视觉 OCR 模型留空则默认复用文本翻译模型。");
        [grp setProperty:@YES forKey:@"hiPlusInjected"];

        [specs addObject:grp];
        [specs addObject:HIPlusMakeSwitch(self, @"启用 AI 中转站服务", @"aiEnabled", YES)];
        [specs addObject:HIPlusMakeSwitch(self, @"默认使用 AI 中转站翻译", @"aiAsDefault", YES)];
        [specs addObject:HIPlusMakeTextField(self, @"中转站地址", @"aiBaseURL", @"https://api.openai.com/v1", NO)];
        [specs addObject:HIPlusMakeTextField(self, @"API Key", @"aiApiKey", @"sk-...", YES)];
        [specs addObject:HIPlusMakeTextField(self, @"文本翻译模型", @"aiModel", @"gpt-4o-mini", NO)];
        [specs addObject:HIPlusMakeTextField(self, @"翻译提示词", @"aiPrompt", @"留空使用默认提示词（支持 {target_lang}）", NO)];
        [specs addObject:HIPlusMakeSwitch(self, @"流式逐字输出 (SSE)", @"aiStream", YES)];
        [specs addObject:HIPlusMakeSwitch(self, @"自动过滤思考过程 (<think>)", @"aiFilterThink", YES)];
        [specs addObject:HIPlusMakeSwitch(self, @"启用 AI 中转站图片 OCR", @"aiOCREnabled", YES)];
        [specs addObject:HIPlusMakeTextField(self, @"视觉 OCR 模型", @"aiOCRModel", @"留空复用翻译模型（需支持图片）", NO)];
        [specs addObject:HIPlusMakeTextField(self, @"OCR 提示词", @"aiOCRPrompt", @"留空使用默认提取提示词", NO)];
        [specs addObject:HIPlusMakeButton(self, @"测试中转站连接", @selector(hiPlus_testConnection))];
        [specs addObject:HIPlusMakeButton(self, @"恢复默认提示词", @selector(hiPlus_resetPrompt))];
    }

    if (specs != orig) {
        @try { [self setValue:specs forKey:@"_specifiers"]; } @catch (NSException *e) {}
    }
    return specs;
}

%new
- (id)hiPlus_getPrefValue:(PSSpecifier *)spec {
    NSString *key = [spec propertyForKey:@"key"];
    id val = [HIPlusPrefs rawValueForKey:key];
    return val ?: [spec propertyForKey:@"default"];
}

%new
- (void)hiPlus_setPrefValue:(id)value specifier:(PSSpecifier *)spec {
    NSString *key = [spec propertyForKey:@"key"];
    [HIPlusPrefs setValue:value forKey:key];
}

%new
- (void)hiPlus_testConnection {
    [[(UIViewController *)self view] endEditing:YES];
    HIPlusOpenAIClient *client = [[HIPlusOpenAIClient alloc] init];
    objc_setAssociatedObject(self, kHIPlusTestClientKey, client, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UIViewController *weakSelf = self;
    [client testConnectionWithCompletion:^(BOOL ok, NSString *message) {
        UIViewController *s = weakSelf;
        if (!s) return;
        HIPlusShowAlert(s, ok ? @"中转站测试通过" : @"中转站测试失败", message);
    }];
}

%new
- (void)hiPlus_resetPrompt {
    [HIPlusPrefs setValue:[HIPlusPrefs defaultSystemPrompt] forKey:@"aiPrompt"];
    [HIPlusPrefs setValue:[HIPlusPrefs defaultOCRPrompt] forKey:@"aiOCRPrompt"];
    [self reloadSpecifiers];
    HIPlusShowAlert(self, @"已重置", @"已恢复默认翻译与 OCR 提示词。");
}

%end

%hook HIBallSettingListController

- (id)specifiers {
    id orig = %orig;
    if (!orig) return orig;
    NSMutableArray *specs = [orig isKindOfClass:[NSMutableArray class]] ? (NSMutableArray *)orig : [orig mutableCopy];

    BOOL alreadyInjected = NO;
    for (PSSpecifier *sp in specs) {
        if ([[sp propertyForKey:@"hiPlusInjected"] boolValue]) {
            alreadyInjected = YES;
            break;
        }
    }
    if (!alreadyInjected) {
        PSSpecifier *grp = HIPlusMakeGroup(@"iOS 16 悬浮球防卡死补丁（HammerItPlus）",
            @"强制主线程窗口调度、实时重绑定活跃 WindowScene、防连点重入死锁、剪贴板读取节流，以及超期自动隐藏保底。");
        [grp setProperty:@YES forKey:@"hiPlusInjected"];

        [specs addObject:grp];
        [specs addObject:HIPlusMakeSwitch(self, @"启用 iOS 16 防卡死修复", @"ballFixEnabled", YES)];
        [specs addObject:HIPlusMakeSwitch(self, @"剪贴板读取防重入节流", @"ballPasteThrottle", YES)];
        [specs addObject:HIPlusMakeSwitch(self, @"在桌面 (SpringBoard) 禁用悬浮球", @"ballDisableInSpringBoard", NO)];
        [specs addObject:HIPlusMakeTextField(self, @"防僵死自动隐藏(秒)", @"ballAutoHideSeconds", @"默认 12（填 0 关闭）", NO)];
    }

    if (specs != orig) {
        @try { [self setValue:specs forKey:@"_specifiers"]; } @catch (NSException *e) {}
    }
    return specs;
}

%new
- (id)hiPlus_getPrefValue:(PSSpecifier *)spec {
    NSString *key = [spec propertyForKey:@"key"];
    id val = [HIPlusPrefs rawValueForKey:key];
    return val ?: [spec propertyForKey:@"default"];
}

%new
- (void)hiPlus_setPrefValue:(id)value specifier:(PSSpecifier *)spec {
    NSString *key = [spec propertyForKey:@"key"];
    [HIPlusPrefs setValue:value forKey:key];
}

%end

%end

#pragma mark - 零副作用安全类发现（仅扫描 HammerIt.dylib 内 34 个类，绝不触发系统类 +initialize）

static BOOL gBallHooked = NO;
static BOOL gPasteHooked = NO;
static BOOL gTranslateHooked = NO;
static BOOL gOCRHooked = NO;
static BOOL gPrefsHooked = NO;

/// 使用 class_copyMethodList 纯元检查方法名，绝对不触发目标类的 +initialize
static BOOL HIPlusClassDefinesMethod(Class cls, SEL targetSel) {
    if (!cls || !targetSel) return NO;
    unsigned int mCount = 0;
    Method *methods = class_copyMethodList(cls, &mCount);
    if (!methods) return NO;
    BOOL found = NO;
    for (unsigned int i = 0; i < mCount; i++) {
        if (method_getName(methods[i]) == targetSel) {
            found = YES;
            break;
        }
    }
    free(methods);
    return found;
}

static void HIPlusScanHammerItImage(const char *imagePath) {
    if (!imagePath || (gBallHooked && gTranslateHooked && gPasteHooked && gOCRHooked)) return;
    unsigned int count = 0;
    const char **classNames = objc_copyClassNamesForImage(imagePath, &count);
    if (!classNames) return;

    SEL ballSel1 = @selector(showHIButtonWindow);
    SEL ballSel2 = @selector(doHammerItOperation:);
    SEL transSel1 = @selector(doTranslateServices:);
    SEL transSel2 = @selector(googleApiTranslate:from:to:);

    for (unsigned int i = 0; i < count; i++) {
        const char *cname = classNames[i];
        if (!cname) continue;
        // 仅用 objc_lookUpClass 避免未注册类开销
        Class cls = objc_lookUpClass(cname);
        if (!cls) continue;

        if (!gBallHooked && HIPlusClassDefinesMethod(cls, ballSel1) && HIPlusClassDefinesMethod(cls, ballSel2)) {
            gBallHooked = YES;
            %init(HIPlusBallGroup, HIPlusBallController = cls);
        }
        if (!gTranslateHooked && HIPlusClassDefinesMethod(cls, transSel1) && HIPlusClassDefinesMethod(cls, transSel2)) {
            gTranslateHooked = YES;
            %init(HIPlusTranslateGroup, HIPlusTranslateVC = cls);
        }
        if (!gPasteHooked && strcmp(cname, "HIPasteboardStorage") == 0) {
            gPasteHooked = YES;
            %init(HIPlusPasteGroup);
        }
    }
    if (!gOCRHooked) {
        Class ccCls = objc_lookUpClass("HammerItCCInterface");
        Class snapCls = objc_lookUpClass("HammerItSnapperInterface");
        if (ccCls || snapCls) {
            gOCRHooked = YES;
            if (ccCls) {
                Class ccMeta = object_getClass(ccCls);
                if (HIPlusClassDefinesMethod(ccMeta, @selector(OCRImage:isTranslate:isFullscreen:replace:rootViewController:))) {
                    // Hammer It 1.7.0+：只 hook 5 参主入口，4 参薄壳自动转发至此，零重复调用
                    %init(HIPlusCCOCR5Group);
                } else if (HIPlusClassDefinesMethod(ccMeta, @selector(OCRImage:isTranslate:isFullscreen:replace:))) {
                    // Hammer It 1.5.0（RootHide）：精确 hook 4 参入口，不向元类注入多余方法
                    %init(HIPlusCCOCR4Group);
                }
            }
            if (snapCls) {
                %init(HIPlusSnapperOCRGroup);
            }
        }
    }
    free(classNames);
}

static void HIPlusTryHookPrefsBundle(void) {
    if (gPrefsHooked) return;
    Class transPrefsCls = objc_lookUpClass("HITranslateSettingListController");
    Class ballPrefsCls = objc_lookUpClass("HIBallSettingListController");
    if (transPrefsCls && ballPrefsCls) {
        gPrefsHooked = YES;
        %init(HIPlusPrefsGroup);
    }
}

static void HIPlusTryScanLoadedHammerItImages(void) {
    uint32_t imgCount = _dyld_image_count();
    for (uint32_t i = 0; i < imgCount; i++) {
        const char *name = _dyld_get_image_name(i);
        if (!name) continue;
        if (strstr(name, "HammerIt.dylib") != NULL) {
            HIPlusScanHammerItImage(name);
        } else if (strstr(name, "HammerItPrefs") != NULL) {
            HIPlusTryHookPrefsBundle();
        }
    }
}

static void HIPlusImageAddedCallback(const struct mach_header *mh, intptr_t vmaddr_slide) {
    if (gBallHooked && gTranslateHooked && gPasteHooked && gPrefsHooked) return;
    Dl_info info;
    if (dladdr(mh, &info) && info.dli_fname) {
        BOOL isTweak = (strstr(info.dli_fname, "HammerIt.dylib") != NULL);
        BOOL isPrefs = (!isTweak && strstr(info.dli_fname, "HammerItPrefs") != NULL);
        if (isTweak || isPrefs) {
            char *dupPath = strdup(info.dli_fname);
            if (!dupPath) return;
            dispatch_async(dispatch_get_main_queue(), ^{
                if (isTweak) {
                    HIPlusScanHammerItImage(dupPath);
                } else {
                    HIPlusTryHookPrefsBundle();
                }
                free(dupPath);
            });
        }
    }
}

%ctor {
    @autoreleasepool {
        // 1. 仅扫描当前已加载的 HammerIt.dylib / HammerItPrefs（不碰任何系统类，耗时 <0.1ms）
        HIPlusTryScanLoadedHammerItImages();

        // 2. 若当前进程后续懒加载 HammerIt.dylib 或在“设置”中点进 HammerItPrefs，异步精准接管
        _dyld_register_func_for_add_image(HIPlusImageAddedCallback);

        NSString *bid = [NSBundle mainBundle].bundleIdentifier;
        if ([bid isEqualToString:@"com.apple.Preferences"]) {
            [[NSNotificationCenter defaultCenter] addObserverForName:NSBundleDidLoadNotification
                                                              object:nil
                                                               queue:[NSOperationQueue mainQueue]
                                                          usingBlock:^(NSNotification * _Nonnull note) {
                HIPlusTryHookPrefsBundle();
            }];
        }
    }
}
