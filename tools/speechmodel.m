// Downloads Apple's offline speech model, so "Hey Claude" is recognised on the phone and works behind other apps.
// speechmodel [en-US]
#import <Foundation/Foundation.h>
#import <dlfcn.h>
@interface NSObject (SpeechAssets)
+ (void)fetchAssetsForLanguage:(NSString *)l urgent:(BOOL)u forceUpgrade:(BOOL)f progress:(void (^)(id))p completion:(void (^)(id, id))c;
- (void)setDictationIsEnabled:(BOOL)on;
- (BOOL)dictationIsEnabled;
+ (NSString *)assetPathForLanguage:(NSString *)l;
@end
int main(int n, char **v) { @autoreleasepool {
    setvbuf(stdout, NULL, _IOLBF, 0);
    dlopen("/System/Library/Frameworks/Speech.framework/Speech", RTLD_NOW);
    NSString *lang = n > 1 ? @(v[1]) : @"en-US"; Class assets = NSClassFromString(@"SFSpeechAssetManager");
    // Apple only delivers the model while Dictation is on (Settings > General > Keyboard).
    dlopen("/System/Library/PrivateFrameworks/AssistantServices.framework/AssistantServices", RTLD_NOW);
    NSObject *prefs = [NSClassFromString(@"AFPreferences") new];
    if (![prefs dictationIsEnabled]) [prefs setDictationIsEnabled:YES];
    printf("dictation on: %d\n", [prefs dictationIsEnabled]);
    printf("installed at: %s\n", [[[assets assetPathForLanguage:lang] description] UTF8String] ?: "nowhere");
    [assets fetchAssetsForLanguage:lang urgent:YES forceUpgrade:NO progress:^(id p) { printf("progress %s\n", [[p description] UTF8String]); }
        completion:^(id a, id b) { printf("answer: %s / %s\n", [[a description] UTF8String] ?: "-", [[b description] UTF8String] ?: "-"); printf("done, now at: %s\n", [[[assets assetPathForLanguage:lang] description] UTF8String] ?: "nowhere"); exit(0); }];
    [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:900]];
    puts("gave up after 15 minutes"); return 1;
} }
