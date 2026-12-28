#import "HIPlusOpenAIClient.h"
#import "HIPlusPrefs.h"

@interface HIPlusOpenAIClient () <NSURLSessionDataDelegate>
@property (nonatomic, strong, nullable) NSURLSession *session;
@property (nonatomic, strong, nullable) NSURLSessionDataTask *task;
@property (nonatomic, strong) NSMutableData *lineBuffer;
@property (nonatomic, strong) NSMutableData *rawResponseData;
@property (nonatomic, strong) NSMutableString *rawContentAccum;
@property (nonatomic, assign) BOOL receivedSSEEvent;
@property (nonatomic, assign) BOOL filterThink;
@property (nonatomic, assign) BOOL sawReasoningField;
@property (nonatomic, assign) NSInteger httpStatusCode;
@property (atomic, assign) BOOL finished;
@property (nonatomic, copy, nullable) HIPlusStreamUpdateBlock updateBlock;
@property (nonatomic, copy, nullable) HIPlusCompletionBlock completionBlock;
@end

@implementation HIPlusOpenAIClient

+ (NSString *)humanReadableLanguageName:(nullable NSString *)langCode {
    if (!langCode || langCode.length == 0) return @"简体中文";
    NSString *lower = [langCode.lowercaseString stringByReplacingOccurrencesOfString:@"_" withString:@"-"];
    NSDictionary<NSString *, NSString *> *map = @{
        @"zh": @"简体中文",
        @"zh-cn": @"简体中文",
        @"zh-hans": @"简体中文",
        @"zh-tw": @"繁体中文",
        @"zh-hk": @"繁体中文",
        @"zh-hant": @"繁体中文",
        @"en": @"English（英语）",
        @"en-us": @"English（英语）",
        @"en-gb": @"English（英语）",
        @"ja": @"日本語（日语）",
        @"jp": @"日本語（日语）",
        @"ko": @"한국어（韩语）",
        @"kor": @"한국어（韩语）",
        @"fr": @"Français（法语）",
        @"de": @"Deutsch（德语）",
        @"es": @"Español（西班牙语）",
        @"ru": @"Русский（俄语）",
        @"pt": @"Português（葡萄牙语）",
        @"it": @"Italiano（意大利语）",
        @"th": @"ไทย（泰语）",
        @"vi": @"Tiếng Việt（越南语）",
        @"ar": @"العربية（阿拉伯语）",
    };
    NSString *mapped = map[lower];
    if (mapped) return mapped;
    // 前缀匹配
    if ([lower hasPrefix:@"zh-hant"]) return @"繁体中文";
    if ([lower hasPrefix:@"zh"]) return @"简体中文";
    if ([lower hasPrefix:@"en"]) return @"English（英语）";
    return langCode;
}

/// 过滤 <think>...</think> 思考段（支持流式未闭合态与跨分片标签）
+ (NSString *)stripThinkTagsFromText:(NSString *)raw isStillThinking:(BOOL *)outThinking {
    if (outThinking) *outThinking = NO;
    if (raw.length == 0) return @"";

    NSMutableString *result = [NSMutableString stringWithCapacity:raw.length];
    NSUInteger pos = 0;
    NSUInteger len = raw.length;
    NSString *openTag = @"<think>";
    NSString *closeTag = @"</think>";

    while (pos < len) {
        NSRange openRange = [raw rangeOfString:openTag
                                       options:NSCaseInsensitiveSearch
                                         range:NSMakeRange(pos, len - pos)];
        if (openRange.location == NSNotFound) {
            // 检查末尾是否存在残缺的 "<thi" 前缀，避免流式瞬间闪出半个标签
            NSString *tail = [raw substringFromIndex:pos];
            NSUInteger partialTrim = 0;
            for (NSUInteger k = MIN(openTag.length - 1, tail.length); k >= 1; k--) {
                NSString *suffix = [[tail substringFromIndex:tail.length - k] lowercaseString];
                if ([openTag hasPrefix:suffix]) {
                    partialTrim = k;
                    break;
                }
            }
            if (partialTrim > 0) {
                [result appendString:[tail substringToIndex:tail.length - partialTrim]];
            } else {
                [result appendString:tail];
            }
            break;
        }

        // 追加 <think> 之前的可见文本
        if (openRange.location > pos) {
            [result appendString:[raw substringWithRange:NSMakeRange(pos, openRange.location - pos)]];
        }

        NSUInteger afterOpen = NSMaxRange(openRange);
        NSRange closeRange = [raw rangeOfString:closeTag
                                        options:NSCaseInsensitiveSearch
                                          range:NSMakeRange(afterOpen, len - afterOpen)];
        if (closeRange.location == NSNotFound) {
            // 仍在思考阶段，未出现闭合标签
            if (outThinking) *outThinking = YES;
            break;
        }
        pos = NSMaxRange(closeRange);
    }

    // 去除思考标签剔除后前导多余换行
    return [result stringByTrimmingCharactersInSet:[NSCharacterSet newlineCharacterSet]];
}

- (void)cancel {
    self.finished = YES;
    if (self.task) {
        [self.task cancel];
        self.task = nil;
    }
    if (self.session) {
        [self.session invalidateAndCancel];
        self.session = nil;
    }
    self.updateBlock = nil;
    self.completionBlock = nil;
}

- (void)dealloc {
    [self cancel];
}

- (void)translateText:(NSString *)sourceText
       targetLanguage:(NSString *)targetLangCode
             onUpdate:(HIPlusStreamUpdateBlock)updateBlock
         onCompletion:(HIPlusCompletionBlock)completionBlock {
    [self cancel];

    HIPlusPrefs *prefs = [HIPlusPrefs shared];
    [prefs reload];

    NSString *apiKey = [prefs.aiApiKey stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (apiKey.length == 0) {
        NSError *err = [NSError errorWithDomain:@"HIPlusOpenAI" code:401 userInfo:@{
            NSLocalizedDescriptionKey: @"尚未配置中转站 API Key，请前往「设置 -> Hammer It -> 翻译服务设置」或「HammerItPlus」填写。"
        }];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completionBlock) completionBlock(nil, err);
        });
        return;
    }

    NSString *endpoint = [HIPlusPrefs normalizedEndpointFromBaseURL:prefs.aiBaseURL];
    NSURL *url = [NSURL URLWithString:endpoint];
    if (!url) {
        NSError *err = [NSError errorWithDomain:@"HIPlusOpenAI" code:400 userInfo:@{
            NSLocalizedDescriptionKey: [NSString stringWithFormat:@"中转站地址格式无效：%@", endpoint]
        }];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completionBlock) completionBlock(nil, err);
        });
        return;
    }

    NSString *targetHuman = [HIPlusOpenAIClient humanReadableLanguageName:targetLangCode];
    NSString *promptTemplate = prefs.aiPrompt.length > 0 ? prefs.aiPrompt : [HIPlusPrefs defaultSystemPrompt];
    NSString *systemPrompt = [promptTemplate stringByReplacingOccurrencesOfString:@"{target_lang}" withString:targetHuman];

    NSDictionary *payload = @{
        @"model": prefs.aiModel.length > 0 ? prefs.aiModel : @"gpt-4o-mini",
        @"stream": @(prefs.aiStream),
        @"temperature": @(0.2),
        @"messages": @[
            @{@"role": @"system", @"content": systemPrompt},
            @{@"role": @"user", @"content": sourceText ?: @""}
        ]
    };

    NSError *jsonErr = nil;
    NSData *bodyData = [NSJSONSerialization dataWithJSONObject:payload options:0 error:&jsonErr];
    if (!bodyData) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completionBlock) completionBlock(nil, jsonErr);
        });
        return;
    }

    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    req.HTTPMethod = @"POST";
    req.timeoutInterval = prefs.aiTimeout;
    [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [req setValue:prefs.aiStream ? @"text/event-stream, application/json" : @"application/json" forHTTPHeaderField:@"Accept"];
    [req setValue:[NSString stringWithFormat:@"Bearer %@", apiKey] forHTTPHeaderField:@"Authorization"];
    req.HTTPBody = bodyData;

    self.finished = NO;
    self.receivedSSEEvent = NO;
    self.sawReasoningField = NO;
    self.httpStatusCode = 0;
    self.filterThink = prefs.aiFilterThink;
    self.lineBuffer = [NSMutableData data];
    self.rawResponseData = [NSMutableData data];
    self.rawContentAccum = [NSMutableString string];
    self.updateBlock = updateBlock;
    self.completionBlock = completionBlock;

    NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    cfg.timeoutIntervalForRequest = prefs.aiTimeout;
    cfg.timeoutIntervalForResource = MAX(prefs.aiTimeout * 2.0, 90.0);

    self.session = [NSURLSession sessionWithConfiguration:cfg delegate:self delegateQueue:nil];
    self.task = [self.session dataTaskWithRequest:req];
    [self.task resume];
}

- (void)recognizeTextFromImage:(UIImage *)image
                    completion:(HIPlusCompletionBlock)completionBlock {
    [self cancel];

    if (!image) {
        NSError *err = [NSError errorWithDomain:@"HIPlusOpenAI" code:400 userInfo:@{
            NSLocalizedDescriptionKey: @"待识别图片为空。"
        }];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completionBlock) completionBlock(nil, err);
        });
        return;
    }

    HIPlusPrefs *prefs = [HIPlusPrefs shared];
    [prefs reload];

    NSString *apiKey = [prefs.aiApiKey stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (apiKey.length == 0) {
        NSError *err = [NSError errorWithDomain:@"HIPlusOpenAI" code:401 userInfo:@{
            NSLocalizedDescriptionKey: @"尚未配置中转站 API Key，请前往「设置 -> HammerItPlus」填写。"
        }];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completionBlock) completionBlock(nil, err);
        });
        return;
    }

    NSString *endpoint = [HIPlusPrefs normalizedEndpointFromBaseURL:prefs.aiBaseURL];
    NSURL *url = [NSURL URLWithString:endpoint];
    if (!url) {
        NSError *err = [NSError errorWithDomain:@"HIPlusOpenAI" code:400 userInfo:@{
            NSLocalizedDescriptionKey: [NSString stringWithFormat:@"中转站地址格式无效：%@", endpoint]
        }];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completionBlock) completionBlock(nil, err);
        });
        return;
    }

    // 后台线程完成图片缩放与 Base64 编码，绝不阻塞主线程 UI
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        CGFloat maxEdge = 1600.0;
        UIImage *scaled = image;
        CGFloat w = image.size.width * image.scale;
        CGFloat h = image.size.height * image.scale;
        if (w > maxEdge || h > maxEdge) {
            CGFloat ratio = maxEdge / MAX(w, h);
            CGSize newSize = CGSizeMake(floor(w * ratio), floor(h * ratio));
            UIGraphicsBeginImageContextWithOptions(newSize, NO, 1.0);
            [image drawInRect:CGRectMake(0, 0, newSize.width, newSize.height)];
            UIImage *resized = UIGraphicsGetImageFromCurrentImageContext();
            UIGraphicsEndImageContext();
            if (resized) scaled = resized;
        }

        NSData *jpegData = UIImageJPEGRepresentation(scaled, 0.82);
        if (!jpegData) {
            NSError *err = [NSError errorWithDomain:@"HIPlusOpenAI" code:422 userInfo:@{
                NSLocalizedDescriptionKey: @"图片 JPEG 编码失败。"
            }];
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completionBlock) completionBlock(nil, err);
            });
            return;
        }

        NSString *b64 = [jpegData base64EncodedStringWithOptions:0];
        NSString *dataURL = [@"data:image/jpeg;base64," stringByAppendingString:b64];
        NSString *ocrModel = prefs.aiOCRModel.length > 0 ? prefs.aiOCRModel : @"gpt-4o-mini";
        NSString *ocrPrompt = prefs.aiOCRPrompt.length > 0 ? prefs.aiOCRPrompt : [HIPlusPrefs defaultOCRPrompt];

        NSDictionary *payload = @{
            @"model": ocrModel,
            @"stream": @NO,
            @"temperature": @(0.1),
            @"messages": @[
                @{@"role": @"system", @"content": ocrPrompt},
                @{
                    @"role": @"user",
                    @"content": @[
                        @{@"type": @"text", @"text": @"请识别并提取这张图片中的全部文字。"},
                        @{@"type": @"image_url", @"image_url": @{@"url": dataURL}}
                    ]
                }
            ]
        };

        NSError *jsonErr = nil;
        NSData *bodyData = [NSJSONSerialization dataWithJSONObject:payload options:0 error:&jsonErr];
        if (!bodyData) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completionBlock) completionBlock(nil, jsonErr);
            });
            return;
        }

        NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
        req.HTTPMethod = @"POST";
        req.timeoutInterval = MAX(prefs.aiTimeout, 60.0);
        [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
        [req setValue:@"application/json" forHTTPHeaderField:@"Accept"];
        [req setValue:[NSString stringWithFormat:@"Bearer %@", apiKey] forHTTPHeaderField:@"Authorization"];
        req.HTTPBody = bodyData;

        self.finished = NO;
        self.receivedSSEEvent = NO;
        self.sawReasoningField = NO;
        self.httpStatusCode = 0;
        self.filterThink = prefs.aiFilterThink;
        self.lineBuffer = [NSMutableData data];
        self.rawResponseData = [NSMutableData data];
        self.rawContentAccum = [NSMutableString string];
        self.updateBlock = nil;
        self.completionBlock = completionBlock;

        NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
        cfg.timeoutIntervalForRequest = MAX(prefs.aiTimeout, 60.0);
        cfg.timeoutIntervalForResource = MAX(prefs.aiTimeout * 2.0, 120.0);

        self.session = [NSURLSession sessionWithConfiguration:cfg delegate:self delegateQueue:nil];
        self.task = [self.session dataTaskWithRequest:req];
        [self.task resume];
    });
}

- (void)testConnectionWithCompletion:(void (^)(BOOL ok, NSString *message))completion {
    NSDate *start = [NSDate date];
    [self translateText:@"Hello, world!"
         targetLanguage:@"zh-Hans"
               onUpdate:^(NSString *visibleText, BOOL isThinking) {}
           onCompletion:^(NSString * _Nullable finalText, NSError * _Nullable error) {
        NSTimeInterval ms = [[NSDate date] timeIntervalSinceDate:start] * 1000.0;
        if (error) {
            if (completion) completion(NO, [NSString stringWithFormat:@"连接失败：%.0fms\n%@", ms, error.localizedDescription]);
        } else {
            if (completion) completion(YES, [NSString stringWithFormat:@"连接成功（%.0fms）\n返回译文：%@", ms, finalText ?: @""]);
        }
    }];
}

#pragma mark - NSURLSessionDataDelegate

- (void)URLSession:(NSURLSession *)session
          dataTask:(NSURLSessionDataTask *)dataTask
didReceiveResponse:(NSURLResponse *)response
 completionHandler:(void (^)(NSURLSessionResponseDisposition))completionHandler {
    if ([response isKindOfClass:[NSHTTPURLResponse class]]) {
        self.httpStatusCode = ((NSHTTPURLResponse *)response).statusCode;
    }
    completionHandler(NSURLSessionResponseAllow);
}

- (void)URLSession:(NSURLSession *)session
          dataTask:(NSURLSessionDataTask *)dataTask
    didReceiveData:(NSData *)data {
    if (self.finished || data.length == 0) return;

    [self.rawResponseData appendData:data];
    [self.lineBuffer appendData:data];

    // 按换行符 \n 切分处理 SSE 数据帧，保证 UTF-8 多字节不被截断
    NSData *nl = [NSData dataWithBytes:"\n" length:1];
    while (YES) {
        NSRange range = [self.lineBuffer rangeOfData:nl options:0 range:NSMakeRange(0, self.lineBuffer.length)];
        if (range.location == NSNotFound) break;

        NSData *lineData = [self.lineBuffer subdataWithRange:NSMakeRange(0, range.location)];
        [self.lineBuffer replaceBytesInRange:NSMakeRange(0, range.location + 1) withBytes:NULL length:0];

        NSString *line = [[NSString alloc] initWithData:lineData encoding:NSUTF8StringEncoding];
        if (!line) continue;
        line = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (line.length == 0) continue;

        if ([line hasPrefix:@"data:"]) {
            self.receivedSSEEvent = YES;
            NSString *payloadStr = [[line substringFromIndex:5] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
            if ([payloadStr isEqualToString:@"[DONE]"]) {
                continue;
            }
            [self handleSSEJsonLine:payloadStr];
        }
    }
}

- (void)handleSSEJsonLine:(NSString *)jsonLine {
    NSData *d = [jsonLine dataUsingEncoding:NSUTF8StringEncoding];
    if (!d) return;
    id obj = [NSJSONSerialization JSONObjectWithData:d options:0 error:nil];
    if (![obj isKindOfClass:[NSDictionary class]]) return;

    NSDictionary *dict = (NSDictionary *)obj;
    NSArray *choices = dict[@"choices"];
    if (![choices isKindOfClass:[NSArray class]] || choices.count == 0) return;

    NSDictionary *first = choices[0];
    if (![first isKindOfClass:[NSDictionary class]]) return;

    NSDictionary *delta = first[@"delta"];
    if (![delta isKindOfClass:[NSDictionary class]]) {
        delta = first[@"message"];
    }
    if (![delta isKindOfClass:[NSDictionary class]]) return;

    id reasoning = delta[@"reasoning_content"] ?: delta[@"reasoning"];
    BOOL hasReasoning = ([reasoning isKindOfClass:[NSString class]] && [(NSString *)reasoning length] > 0);
    if (hasReasoning) {
        self.sawReasoningField = YES;
    }

    id content = delta[@"content"];
    if ([content isKindOfClass:[NSString class]] && [(NSString *)content length] > 0) {
        [self.rawContentAccum appendString:(NSString *)content];
    }

    BOOL isThinking = NO;
    NSString *visible = self.filterThink
        ? [HIPlusOpenAIClient stripThinkTagsFromText:self.rawContentAccum isStillThinking:&isThinking]
        : [self.rawContentAccum copy];

    if (self.filterThink && visible.length == 0 && (isThinking || self.sawReasoningField)) {
        isThinking = YES;
    }

    HIPlusStreamUpdateBlock upd = self.updateBlock;
    if (upd && !self.finished) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!self.finished) {
                upd(visible, isThinking);
            }
        });
    }
}

- (void)URLSession:(NSURLSession *)session
              task:(NSURLSessionTask *)task
didCompleteWithError:(nullable NSError *)error {
    if (self.finished) return;
    self.finished = YES;

    HIPlusCompletionBlock comp = self.completionBlock;
    self.updateBlock = nil;
    self.completionBlock = nil;
    [self.session finishTasksAndInvalidate];
    self.session = nil;
    self.task = nil;

    if (error) {
        if (error.code == NSURLErrorCancelled) return;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (comp) comp(nil, error);
        });
        return;
    }

    // 处理未以 \n 结尾的残余 SSE 行
    if (self.receivedSSEEvent && self.lineBuffer.length > 0) {
        NSString *tail = [[NSString alloc] initWithData:self.lineBuffer encoding:NSUTF8StringEncoding];
        tail = [tail stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if ([tail hasPrefix:@"data:"]) {
            NSString *payloadStr = [[tail substringFromIndex:5] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
            if (![payloadStr isEqualToString:@"[DONE]"]) {
                [self handleSSEJsonLine:payloadStr];
            }
        }
    }

    // 情况 1：非 2xx HTTP 状态码，尝试提取 API 错误详情
    if (self.httpStatusCode >= 400 || (!self.receivedSSEEvent && self.rawContentAccum.length == 0)) {
        id jsonObj = [NSJSONSerialization JSONObjectWithData:self.rawResponseData options:0 error:nil];
        if ([jsonObj isKindOfClass:[NSDictionary class]]) {
            NSDictionary *dict = (NSDictionary *)jsonObj;
            if (dict[@"error"]) {
                id errVal = dict[@"error"];
                NSString *msg = [errVal isKindOfClass:[NSDictionary class]] ? (errVal[@"message"] ?: [errVal description]) : [errVal description];
                NSError *apiErr = [NSError errorWithDomain:@"HIPlusOpenAI" code:self.httpStatusCode ?: 500 userInfo:@{
                    NSLocalizedDescriptionKey: [NSString stringWithFormat:@"API 错误 (HTTP %ld)：%@", (long)self.httpStatusCode, msg]
                }];
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (comp) comp(nil, apiErr);
                });
                return;
            }
            // 非流式正常 JSON 响应回退解析
            NSArray *choices = dict[@"choices"];
            if ([choices isKindOfClass:[NSArray class]] && choices.count > 0) {
                NSDictionary *msgObj = choices[0][@"message"];
                if ([msgObj isKindOfClass:[NSDictionary class]] && [msgObj[@"content"] isKindOfClass:[NSString class]]) {
                    NSString *rawText = msgObj[@"content"];
                    NSString *finalText = self.filterThink
                        ? [HIPlusOpenAIClient stripThinkTagsFromText:rawText isStillThinking:NULL]
                        : [rawText stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
                    dispatch_async(dispatch_get_main_queue(), ^{
                        if (comp) comp(finalText, nil);
                    });
                    return;
                }
            }
        }
        if (self.httpStatusCode >= 400) {
            NSString *bodyPreview = [[NSString alloc] initWithData:self.rawResponseData encoding:NSUTF8StringEncoding] ?: @"";
            if (bodyPreview.length > 240) bodyPreview = [bodyPreview substringToIndex:240];
            NSError *httpErr = [NSError errorWithDomain:@"HIPlusOpenAI" code:self.httpStatusCode userInfo:@{
                NSLocalizedDescriptionKey: [NSString stringWithFormat:@"HTTP %ld 请求失败：%@", (long)self.httpStatusCode, bodyPreview]
            }];
            dispatch_async(dispatch_get_main_queue(), ^{
                if (comp) comp(nil, httpErr);
            });
            return;
        }
    }

    NSString *finalText = self.filterThink
        ? [HIPlusOpenAIClient stripThinkTagsFromText:self.rawContentAccum isStillThinking:NULL]
        : [self.rawContentAccum stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];

    if (finalText.length == 0) {
        NSError *emptyErr = [NSError errorWithDomain:@"HIPlusOpenAI" code:-1 userInfo:@{
            NSLocalizedDescriptionKey: @"中转站返回内容为空，请检查模型名或额度。"
        }];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (comp) comp(nil, emptyErr);
        });
        return;
    }

    dispatch_async(dispatch_get_main_queue(), ^{
        if (comp) comp(finalText, nil);
    });
}

@end
