// Lets an app switch iOS's kiosk mode (Autonomous Single App Mode) on for itself, which normally needs a managed device.
// dockmode <bundle id> to allow it, dockmode off to take that back. Needs openapp.entitlements plus profiled access.
#import <Foundation/Foundation.h>
#import <dlfcn.h>
@interface NSObject (MC)
+ (id)sharedConnection; - (NSArray *)autonomousSingleAppModePermittedBundleIDs; - (BOOL)isInSingleAppMode;
- (BOOL)applyRestrictionDictionary:(NSDictionary *)d clientType:(NSString *)t clientUUID:(NSString *)u localizedClientDescription:(NSString *)l
    localizedWarningMessage:(NSString *)w outRestrictionChanged:(BOOL *)r outEffectiveSettingsChanged:(BOOL *)s outError:(NSError **)e;
@end
int main(int n, char **v) { @autoreleasepool {
    if (n < 2) return fprintf(stderr, "dockmode <bundle id> | off\n"), 2;
    dlopen("/System/Library/PrivateFrameworks/ManagedConfiguration.framework/ManagedConfiguration", RTLD_NOW);
    id mc = [NSClassFromString(@"MCProfileConnection") sharedConnection];
    NSArray *apps = strcmp(v[1], "off") ? @[@(v[1])] : @[];
    for (NSString *kind in @[@"union", @"intersection"]) {
        NSDictionary *d = apps.count ? @{kind: @{@"autonomousSingleAppModePermittedAppIDs": @{@"values": apps}}} : @{};
        BOOL a = NO, b = NO; NSError *e = nil;
        BOOL ok = [mc applyRestrictionDictionary:d clientType:@"local.car.dock" clientUUID:@"local.car.dock" localizedClientDescription:@"Car dock"
            localizedWarningMessage:nil outRestrictionChanged:&a outEffectiveSettingsChanged:&b outError:&e];
        NSArray *now = [mc autonomousSingleAppModePermittedBundleIDs];
        printf("%s: ok %d changed %d %d %s, allowed now: %s\n", kind.UTF8String, ok, a, b, e.description.UTF8String ?: "", [now componentsJoinedByString:@" "].UTF8String ?: "none");
        if (!apps.count || [now containsObject:apps[0]]) return 0;
    }
    return 1;
} }
