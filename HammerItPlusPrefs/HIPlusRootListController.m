#import "HIPlusRootListController.h"
#import "HIPlusPrefs.h"
#import "HIPlusOpenAIClient.h"

@interface HIPlusRootListController ()
@property (nonatomic, strong, nullable) NSMutableArray *hiPlusSpecs;
@property (nonatomic, strong, nullable) HIPlusOpenAIClient *testClient;
@end

@implementation HIPlusRootListController

- (NSArray *)specifiers {
    if (!self.hiPlusSpecs) {
        self.hiPlusSpecs = [self loadSpecifiersFromPlistName:@"Root" target:self];
    }
    return self.hiPlusSpecs;
}

- (void)reloadSpecifiers {
    self.hiPlusSpecs = nil;
    [super reloadSpecifiers];
}

- (id)readPreferenceValue:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    id val = [HIPlusPrefs rawValueForKey:key];
    return val ?: [specifier propertyForKey:@"default"];
}

- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    [HIPlusPrefs setValue:value forKey:key];
}

- (void)testConnection {
    [self.view endEditing:YES];
    self.testClient = [[HIPlusOpenAIClient alloc] init];
    __weak typeof(self) weakSelf = self;
    [self.testClient testConnectionWithCompletion:^(BOOL ok, NSString *message) {
        typeof(self) s = weakSelf;
        if (!s) return;
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:(ok ? @"中转站测试通过" : @"中转站测试失败")
                                                                       message:message
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:nil]];
        [s presentViewController:alert animated:YES completion:nil];
    }];
}

- (void)resetPrompt {
    [HIPlusPrefs setValue:[HIPlusPrefs defaultSystemPrompt] forKey:@"aiPrompt"];
    [self reloadSpecifiers];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"已重置"
                                                                   message:@"已恢复内置默认翻译提示词。"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end
