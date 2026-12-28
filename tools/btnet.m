// Reconnects paired phones over Bluetooth, to bring back shared internet without a tap.
// btnet list | connect | disconnect | keep
// keep: runs forever. While the phone is charging and has no Wi-Fi, it brings the Bluetooth internet link back.
#import <Foundation/Foundation.h>
#import <dlfcn.h>
#import <net/if.h>
#import <ifaddrs.h>
#import <arpa/inet.h>
@interface NSObject (BT)
+ (id)sharedInstance; + (void)setSharedInstanceQueue:(dispatch_queue_t)q;
- (BOOL)available; - (BOOL)enabled; - (NSArray *)pairedDevices; - (NSString *)name; - (BOOL)connected; - (void)connect; - (void)disconnect;
@end
static void spin(double s) { [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:s]]; }
// True when the interface has a real address, not a self-assigned one.
static BOOL online(const char *name) {
    struct ifaddrs *all, *i; BOOL yes = NO;
    if (getifaddrs(&all)) return NO;
    for (i = all; i; i = i->ifa_next)
        if (i->ifa_addr && i->ifa_addr->sa_family == AF_INET && !strcmp(i->ifa_name, name) &&
            (ntohl(((struct sockaddr_in *)i->ifa_addr)->sin_addr.s_addr) >> 16) != 0xA9FE) yes = YES;
    freeifaddrs(all); return yes;
}
static BOOL charging(void) {
    static CFTypeRef (*info)(void); static CFStringRef (*source)(CFTypeRef);
    if (!info) {
        void *io = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW);
        info = dlsym(io, "IOPSCopyPowerSourcesInfo"); source = dlsym(io, "IOPSGetProvidingPowerSourceType");
    }
    if (!info || !source) return YES;
    CFTypeRef i = info(); if (!i) return YES;
    CFStringRef s = source(i); BOOL yes = s && CFEqual(s, CFSTR("AC Power"));
    CFRelease(i); return yes;
}
static void say(NSString *s) {
    static NSString *last; if ([s isEqual:last]) return; last = [s copy];
    time_t t = time(NULL); char b[32]; strftime(b, sizeof b, "%m-%d %H:%M:%S", localtime(&t));
    printf("%s %s\n", b, s.UTF8String);
}
static void keep(id bt) {
    for (;;) { @autoreleasepool {
        if (online("en3")) say(@"online over Bluetooth");
        else if (online("en0")) say(@"online over Wi-Fi");
        else if (!charging()) say(@"not charging, waiting");
        else if (![bt available] || ![bt enabled]) say(@"Bluetooth is off");
        else {
            say(@"offline, reconnecting");
            for (id d in [bt pairedDevices]) if (![d connected]) [d connect];
            for (int i = 0; i < 20 && !online("en3"); i++) spin(0.5);
            if (online("en3")) continue;
        }
        spin(5);
    } }
}
int main(int n, char **v) { @autoreleasepool {
    if (n > 1 && !strcmp(v[1], "power")) return charging() ? 0 : 1;   // for scripts: 0 while charging
    setvbuf(stdout, NULL, _IOLBF, 0);
    dlopen("/System/Library/PrivateFrameworks/BluetoothManager.framework/BluetoothManager", RTLD_NOW);
    id bt = [NSClassFromString(@"BluetoothManager") sharedInstance];
    for (int i = 0; i < 20 && ![bt available]; i++) spin(0.25);
    printf("bluetooth ready %d, on %d\n", [bt available], [bt enabled]);
    NSArray *all = [bt pairedDevices];
    for (id d in all) printf("paired: %s, connected %d\n", [d name].UTF8String, [d connected]);
    if (n > 1 && !strcmp(v[1], "keep")) keep(bt);
    if (n > 1 && !strcmp(v[1], "disconnect")) { for (id d in all) [d disconnect]; spin(3); }
    if (n > 1 && !strcmp(v[1], "connect")) {
        for (id d in all) if (![d connected]) [d connect];
        for (int i = 0; i < 40 && !if_nametoindex("en3"); i++) spin(0.5);
        for (id d in all) printf("now: %s, connected %d\n", [d name].UTF8String, [d connected]);
    }
    printf("bluetooth internet link: %s\n", if_nametoindex("en3") ? "up" : "down");
} }
