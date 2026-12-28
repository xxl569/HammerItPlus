#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^HIPlusStreamUpdateBlock)(NSString *visibleText, BOOL isThinking);
typedef void (^HIPlusCompletionBlock)(NSString * _Nullable finalText, NSError * _Nullable error);

@interface HIPlusOpenAIClient : NSObject

+ (NSString *)humanReadableLanguageName:(nullable NSString *)langCode;

/// 发起 OpenAI 兼容文本翻译请求（支持流式 SSE、非流式回退与 <think> 思考过滤）
- (void)translateText:(NSString *)sourceText
       targetLanguage:(NSString *)targetLangCode
             onUpdate:(HIPlusStreamUpdateBlock)updateBlock
         onCompletion:(HIPlusCompletionBlock)completionBlock;

/// 发起 OpenAI Vision 多模态图片 OCR 识别请求
- (void)recognizeTextFromImage:(UIImage *)image
                    completion:(HIPlusCompletionBlock)completionBlock;

/// 设置页“测试中转站连接”使用
- (void)testConnectionWithCompletion:(void (^)(BOOL ok, NSString *message))completion;

/// 取消当前进行中的请求
- (void)cancel;

@end

NS_ASSUME_NONNULL_END
