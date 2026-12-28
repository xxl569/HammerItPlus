#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

static NSString *const kHIPlusPrefsDomain = @"com.xxl569.hammeritplus";
static NSString *const kHIPlusPrefsNotification = @"com.xxl569.hammeritplus/prefsChanged";
static const NSInteger kHIPlusServiceAI = 99;

@interface HIPlusPrefs : NSObject

+ (instancetype)shared;
- (void)reload;

// AI 中转站翻译配置
@property (nonatomic, assign, readonly) BOOL aiEnabled;
@property (nonatomic, assign, readonly) BOOL aiAsDefault;
@property (nonatomic, copy, readonly) NSString *aiBaseURL;
@property (nonatomic, copy, readonly) NSString *aiApiKey;
@property (nonatomic, copy, readonly) NSString *aiModel;
@property (nonatomic, copy, readonly) NSString *aiPrompt;
@property (nonatomic, assign, readonly) BOOL aiStream;
@property (nonatomic, assign, readonly) BOOL aiFilterThink;
@property (nonatomic, assign, readonly) NSTimeInterval aiTimeout;

// iOS 16 悬浮球防卡死配置
@property (nonatomic, assign, readonly) BOOL ballFixEnabled;
@property (nonatomic, assign, readonly) NSTimeInterval ballAutoHideSeconds;
@property (nonatomic, assign, readonly) BOOL ballDisableInSpringBoard;
@property (nonatomic, assign, readonly) BOOL ballPasteThrottle;

// 便捷写入（供设置页使用）
+ (void)setValue:(nullable id)value forKey:(NSString *)key;
+ (nullable id)rawValueForKey:(NSString *)key;
+ (NSString *)defaultSystemPrompt;
+ (NSString *)normalizedEndpointFromBaseURL:(NSString *)baseURL;

@end

NS_ASSUME_NONNULL_END
