// Lets an app run, and start sound, while another app is on screen: it asks iOS to treat the app as visible.
// awake <bundle id> [seconds] [domain:name ...]   holds until stopped, or for that many seconds
#import <Foundation/Foundation.h>
#import <dlfcn.h>
@interface NSObject (RBS)
+ (id)predicateMatchingBundleIdentifier:(NSString *)b; + (id)handleForPredicate:(id)p error:(NSError **)e; - (int)pid;
+ (id)identifierWithPid:(int)p; + (id)targetWithProcessIdentifier:(id)i; + (id)attributeWithDomain:(NSString *)d name:(NSString *)n;
- (id)initWithExplanation:(NSString *)x target:(id)t attributes:(NSArray *)a; - (BOOL)acquireWithError:(NSError **)e; - (void)invalidate;
@end
int main(int n, char **v) { @autoreleasepool {
    setvbuf(stdout, NULL, _IOLBF, 0);
    if (n < 2) return fprintf(stderr, "awake <bundle id> [seconds] [domain:name ...]\n"), 2;
    dlopen("/System/Library/PrivateFrameworks/RunningBoardServices.framework/RunningBoardServices", RTLD_NOW);
    NSError *e = nil;
    id handle = [NSClassFromString(@"RBSProcessHandle") handleForPredicate:[NSClassFromString(@"RBSProcessPredicate") predicateMatchingBundleIdentifier:@(v[1])] error:&e];
    if (!handle) return printf("not running: %s\n", e.localizedDescription.UTF8String), 1;
    NSMutableArray *attributes = [NSMutableArray array];
    NSArray *names = n > 3 ? nil : @[@"com.apple.frontboard:Visibility", @"com.apple.frontboard:Workspace-ForegroundActive", @"com.apple.mediaexperience:MediaPlayback"];
    if (!names) { NSMutableArray *m = [NSMutableArray array]; for (int i = 3; i < n; i++) [m addObject:@(v[i])]; names = m; }
    for (NSString *name in names) {
        NSArray *p = [name componentsSeparatedByString:@":"];
        [attributes addObject:[NSClassFromString(@"RBSDomainAttribute") attributeWithDomain:p[0] name:p[1]]];
    }
    id target = [NSClassFromString(@"RBSTarget") targetWithProcessIdentifier:[NSClassFromString(@"RBSProcessIdentifier") identifierWithPid:[handle pid]]];
    id hold = [[NSClassFromString(@"RBSAssertion") alloc] initWithExplanation:@"car dock" target:target attributes:attributes];
    BOOL ok = [hold acquireWithError:&e];
    printf("pid %d held %d %s\n", [handle pid], ok, e ? e.description.UTF8String : "");
    if (!ok) return 1;
    [NSRunLoop.mainRunLoop runUntilDate:n > 2 && atof(v[2]) > 0 ? [NSDate dateWithTimeIntervalSinceNow:atof(v[2])] : NSDate.distantFuture];
    [hold invalidate];
} return 0; }
