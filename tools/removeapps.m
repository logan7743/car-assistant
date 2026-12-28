// Uninstalls apps the normal way, as if from the home screen. removeapps list | removeapps <bundle id> ...
#import <Foundation/Foundation.h>
#import <dlfcn.h>
@interface NSObject (LS)
+ (id)defaultWorkspace; - (NSArray *)allInstalledApplications; - (NSString *)applicationIdentifier; - (NSString *)applicationType;
- (BOOL)isDeletable; - (BOOL)uninstallApplication:(NSString *)i withOptions:(id)o error:(NSError **)e usingBlock:(id)b;
@end
int main(int n, char **v) { @autoreleasepool {
    dlopen("/System/Library/Frameworks/CoreServices.framework/CoreServices", RTLD_NOW);
    id ws = [NSClassFromString(@"LSApplicationWorkspace") defaultWorkspace];
    NSMutableDictionary *all = [NSMutableDictionary new];
    for (id a in [ws allInstalledApplications]) if ([a applicationIdentifier]) all[[a applicationIdentifier]] = a;
    if (n < 2) return 1;
    if (!strcmp(v[1], "list")) {
        for (NSString *i in [all.allKeys sortedArrayUsingSelector:@selector(compare:)])
            if ([all[i] isDeletable] || ![[all[i] applicationType] isEqual:@"System"]) printf("%s %s deletable %d\n", i.UTF8String, [[all[i] applicationType] UTF8String], [all[i] isDeletable]);
        return 0;
    }
    for (int k = 1; k < n; k++) {
        NSString *i = @(v[k]); NSError *e = nil;
        if (!all[i]) { printf("%s: not installed\n", v[k]); continue; }
        BOOL ok = [ws uninstallApplication:i withOptions:nil error:&e usingBlock:nil];
        printf("%s: %s %s\n", v[k], ok ? "removed" : "FAILED", e ? e.localizedDescription.UTF8String : "");
    }
} }
