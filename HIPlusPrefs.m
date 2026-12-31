#import "HIPlusPrefs.h"
#import <CoreFoundation/CoreFoundation.h>
#import <dlfcn.h>

typedef int (*libSandy_applyProfile_fn)(const char *profileName);
typedef const char *(*jbroot_fn)(const char *path);

static const int kHIPlusImageAnchor = 0;

static void HIPlusApplyLibSandyOnce(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        void *handle = NULL;
        // 1. 优先尝试已加载的 roothide jbroot 符号
        jbroot_fn jbrootFunc = (jbroot_fn)dlsym(RTLD_DEFAULT, "jbroot");
        if (jbrootFunc) {
            const char *rhPath = jbrootFunc("/usr/lib/libsandy.dylib");
            if (rhPath) {
                handle = dlopen(rhPath, RTLD_LAZY);
            }
        }
        // 2. 零依赖反推自身镜像所在的 jbroot 前缀（用数据锚点地址避开 arm64e PAC 指针问题）
        if (!handle) {
            Dl_info info;
            if (dladdr((const void *)&kHIPlusImageAnchor, &info) && info.dli_fname) {
                NSString *selfPath = [NSString stringWithUTF8String:info.dli_fname];
                NSRange libRange = [selfPath rangeOfString:@"/Library/"];
                if (libRange.location != NSNotFound && libRange.location > 0) {
                    NSString *rootPrefix = [selfPath substringToIndex:libRange.location];
                    NSString *sandyPath = [rootPrefix stringByAppendingString:@"/usr/lib/libsandy.dylib"];
                    handle = dlopen(sandyPath.fileSystemRepresentation, RTLD_LAZY);
                }
            }
        }
        // 3. 回退尝试 @loader_path/.jbroot 与常见 rootless / rootful 路径
        if (!handle) {
            const char *candidates[] = {
                "@loader_path/.jbroot/usr/lib/libsandy.dylib",
                "/var/jb/usr/lib/libsandy.dylib",
                "/usr/lib/libsandy.dylib",
                NULL
            };
            for (int i = 0; candidates[i] != NULL; i++) {
                handle = dlopen(candidates[i], RTLD_LAZY);
                if (handle) break;
            }
        }
        if (!handle) {
            handle = RTLD_DEFAULT;
        }
        libSandy_applyProfile_fn applyFn = (libSandy_applyProfile_fn)dlsym(handle, "libSandy_applyProfile");
        if (applyFn) {
            applyFn("HammerItPlus");
        }
    });
}

static NSString *HIPlusPrefsFilePath(void) {
    return @"/var/mobile/Library/Preferences/com.xxl569.hammeritplus.plist";
}

@interface HIPlusPrefs ()
@property (nonatomic, copy) NSDictionary *cache;
@end

@implementation HIPlusPrefs

+ (instancetype)shared {
    static HIPlusPrefs *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[HIPlusPrefs alloc] init];
    });
    return instance;
}

static void HIPlusDarwinCallback(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    [[HIPlusPrefs shared] reload];
}

- (instancetype)init {
    self = [super init];
    if (self) {
        HIPlusApplyLibSandyOnce();
        [self reload];
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            (__bridge const void *)(self),
            HIPlusDarwinCallback,
            (__bridge CFStringRef)kHIPlusPrefsNotification,
            NULL,
            CFNotificationSuspensionBehaviorDeliverImmediately
        );
    }
    return self;
}

+ (NSString *)defaultSystemPrompt {
    return @"你是一个专业、精准的翻译助手。请将用户提供的文本准确翻译为{target_lang}，保持原文语气、格式与换行，仅输出最终译文，不要添加任何解释、前缀或额外说明。";
}

+ (NSString *)defaultOCRPrompt {
    return @"你是一个高精度的 OCR 文字识别引擎。请准确提取图片中的全部可见文字，保持原有的段落与换行顺序，仅输出识别出的纯文本，不要添加任何说明、序号或 Markdown 代码块包裹。";
}

+ (NSString *)normalizedEndpointFromBaseURL:(NSString *)baseURL {
    NSString *trimmed = [baseURL stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length == 0) {
        return @"https://api.openai.com/v1/chat/completions";
    }
    while ([trimmed hasSuffix:@"/"]) {
        trimmed = [trimmed substringToIndex:trimmed.length - 1];
    }
    if (![trimmed hasPrefix:@"http://"] && ![trimmed hasPrefix:@"https://"]) {
        trimmed = [@"https://" stringByAppendingString:trimmed];
    }
    if ([trimmed hasSuffix:@"/chat/completions"]) {
        return trimmed;
    }
    if ([trimmed hasSuffix:@"/v1"]) {
        return [trimmed stringByAppendingString:@"/chat/completions"];
    }
    return [trimmed stringByAppendingString:@"/v1/chat/completions"];
}

- (void)reload {
    HIPlusApplyLibSandyOnce();
    NSMutableDictionary *merged = [NSMutableDictionary dictionary];

    // 1. 直接读共享 plist（经 libSandy 放行，全沙盒可用）
    NSDictionary *fileDict = [NSDictionary dictionaryWithContentsOfFile:HIPlusPrefsFilePath()];
    if ([fileDict isKindOfClass:[NSDictionary class]]) {
        [merged addEntriesFromDictionary:fileDict];
    }

    // 2. 补充 CFPreferences 缓存
    CFStringRef domain = (__bridge CFStringRef)kHIPlusPrefsDomain;
    CFPreferencesAppSynchronize(domain);
    CFArrayRef keys = CFPreferencesCopyKeyList(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    if (keys) {
        CFDictionaryRef cfDict = CFPreferencesCopyMultiple(keys, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
        if (cfDict) {
            [merged addEntriesFromDictionary:(__bridge NSDictionary *)cfDict];
            CFRelease(cfDict);
        }
        CFRelease(keys);
    }

    @synchronized (self) {
        self.cache = [merged copy];
    }
}

+ (nullable id)rawValueForKey:(NSString *)key {
    HIPlusPrefs *prefs = [self shared];
    [prefs reload];
    @synchronized (prefs) {
        return prefs.cache[key];
    }
}

+ (void)setValue:(nullable id)value forKey:(NSString *)key {
    if (!key.length) return;
    HIPlusApplyLibSandyOnce();

    // 写 CFPreferences
    CFStringRef domain = (__bridge CFStringRef)kHIPlusPrefsDomain;
    CFPreferencesSetAppValue((__bridge CFStringRef)key, (__bridge CFPropertyListRef)value, domain);
    CFPreferencesAppSynchronize(domain);

    // 同步落盘 plist，确保跨沙盒 App 立即读到最新值
    NSString *path = HIPlusPrefsFilePath();
    NSMutableDictionary *dict = [[NSDictionary dictionaryWithContentsOfFile:path] mutableCopy] ?: [NSMutableDictionary dictionary];
    if (value) {
        dict[key] = value;
    } else {
        [dict removeObjectForKey:key];
    }
    [dict writeToFile:path atomically:YES];

    [[self shared] reload];
    CFNotificationCenterPostNotification(
        CFNotificationCenterGetDarwinNotifyCenter(),
        (__bridge CFStringRef)kHIPlusPrefsNotification,
        NULL,
        NULL,
        true
    );
}

- (BOOL)boolForKey:(NSString *)key defaultVal:(BOOL)def {
    @synchronized (self) {
        id val = self.cache[key];
        return val ? [val boolValue] : def;
    }
}

- (NSString *)stringForKey:(NSString *)key defaultVal:(NSString *)def {
    @synchronized (self) {
        id val = self.cache[key];
        if ([val isKindOfClass:[NSString class]]) {
            NSString *s = (NSString *)val;
            if (s.length > 0) return s;
        }
        return def;
    }
}

- (NSTimeInterval)doubleForKey:(NSString *)key defaultVal:(NSTimeInterval)def minVal:(NSTimeInterval)minVal maxVal:(NSTimeInterval)maxVal {
    @synchronized (self) {
        id val = self.cache[key];
        if (!val) return def;
        NSTimeInterval v = [val doubleValue];
        if (v < minVal) return minVal;
        if (v > maxVal) return maxVal;
        return v;
    }
}

- (BOOL)aiEnabled { return [self boolForKey:@"aiEnabled" defaultVal:YES]; }
- (BOOL)aiAsDefault { return [self boolForKey:@"aiAsDefault" defaultVal:YES]; }
- (NSString *)aiBaseURL { return [self stringForKey:@"aiBaseURL" defaultVal:@"https://api.openai.com/v1"]; }
- (NSString *)aiApiKey { return [self stringForKey:@"aiApiKey" defaultVal:@""]; }
- (NSString *)aiModel { return [self stringForKey:@"aiModel" defaultVal:@"gpt-4o-mini"]; }
- (NSString *)aiPrompt { return [self stringForKey:@"aiPrompt" defaultVal:[HIPlusPrefs defaultSystemPrompt]]; }
- (BOOL)aiStream { return [self boolForKey:@"aiStream" defaultVal:YES]; }
- (BOOL)aiFilterThink { return [self boolForKey:@"aiFilterThink" defaultVal:YES]; }
- (NSTimeInterval)aiTimeout { return [self doubleForKey:@"aiTimeout" defaultVal:45.0 minVal:5.0 maxVal:180.0]; }

- (BOOL)aiOCREnabled { return [self boolForKey:@"aiOCREnabled" defaultVal:YES]; }
- (NSString *)aiOCRModel {
    NSString *m = [self stringForKey:@"aiOCRModel" defaultVal:@""];
    return m.length > 0 ? m : self.aiModel;
}
- (NSString *)aiOCRPrompt { return [self stringForKey:@"aiOCRPrompt" defaultVal:[HIPlusPrefs defaultOCRPrompt]]; }

- (BOOL)ballFixEnabled { return [self boolForKey:@"ballFixEnabled" defaultVal:YES]; }
- (NSTimeInterval)ballAutoHideSeconds { return [self doubleForKey:@"ballAutoHideSeconds" defaultVal:12.0 minVal:0.0 maxVal:120.0]; }
- (BOOL)ballDisableInSpringBoard { return [self boolForKey:@"ballDisableInSpringBoard" defaultVal:NO]; }
- (BOOL)ballPasteThrottle { return [self boolForKey:@"ballPasteThrottle" defaultVal:YES]; }

@end
