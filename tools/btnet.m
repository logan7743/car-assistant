// Reconnects paired phones over Bluetooth, to bring back shared internet without a tap.
// btnet list | connect | disconnect | keep | wifi | leave-wifi | allow-wifi
// keep: runs forever. While this phone is charging, it brings the Bluetooth link back: at once with no Wi-Fi, once a minute with it.
// In the driveway iOS clings to a home Wi-Fi that is too weak to use, and every request hangs. keep leaves such a Wi-Fi once the Bluetooth internet is proven to work.
// keep also reads the owner's stay-awake policy (the same file the app writes): it reconnects the phone they picked, never leaves a Wi-Fi they picked, and rejoins those networks when offline.
#import <Foundation/Foundation.h>
#import <dlfcn.h>
#import <net/if.h>
#import <ifaddrs.h>
#import <arpa/inet.h>
#import <netinet/in.h>
#import <sys/socket.h>
#import <fcntl.h>
#import <poll.h>
#import <errno.h>
@interface NSObject (BT)
+ (id)sharedInstance; + (void)setSharedInstanceQueue:(dispatch_queue_t)q;
- (BOOL)available; - (BOOL)enabled; - (NSArray *)pairedDevices; - (NSString *)name; - (BOOL)connected; - (void)connect; - (void)disconnect; - (unsigned)majorClass; - (BOOL)isAppleAudioDevice;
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
// Phones only. Paired headphones wait in the same queue, about 5 seconds each, so asking for all of them kept the phone waiting over a minute.
static BOOL phone(id d) {
    if ([d respondsToSelector:@selector(majorClass)] && [d majorClass]) return [d majorClass] == 0x200;   // "phone" in the Bluetooth standard's class number
    return !([d respondsToSelector:@selector(isAppleAudioDevice)] && [d isAppleAudioDevice]);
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
// The networks and devices the owner chose in the app, from the same file the stay-awake daemon reads.
static NSArray *policy(NSString *key) {
    NSData *d = [NSData dataWithContentsOfFile:@"/var/jb/var/mobile/assistant/awake-policy.json"];
    id j = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
    id v = [j isKindOfClass:[NSDictionary class]] ? j[key] : nil;
    return [v isKindOfClass:[NSArray class]] ? v : @[];
}
// Same match as the stay-awake daemon: case-insensitive, exact for Wi-Fi SSIDs, substring for Bluetooth names.
static BOOL listHas(NSArray *list, NSString *value, BOOL exact) {
    if (![list isKindOfClass:[NSArray class]] || !value.length) return NO;
    NSString *v = value.lowercaseString;
    for (id e in list) {
        if (![e isKindOfClass:[NSString class]]) continue;
        NSString *want = [e lowercaseString]; if (!want.length) continue;
        if (exact ? [v isEqualToString:want] : ([v isEqualToString:want] || [v containsString:want])) return YES;
    }
    return NO;
}
// Signal strength of the Wi-Fi this phone is on, in dBm (-50 is strong, -85 hardly usable), or 0 when it isn't on one. Leaves it when asked.
static int wifi(BOOL leave) {
    static void *lib, *client; static CFArrayRef (*devices)(void *); static CFTypeRef (*property)(void *, CFStringRef); static int (*drop)(void *); static CFTypeRef (*network)(void *); static void (*rest)(void *, CFTypeRef);
    if (!lib) {
        lib = dlopen("/System/Library/PrivateFrameworks/MobileWiFi.framework/MobileWiFi", RTLD_NOW);
        void *(*create)(CFAllocatorRef, int) = dlsym(lib, "WiFiManagerClientCreate");
        devices = dlsym(lib, "WiFiManagerClientCopyDevices"); property = dlsym(lib, "WiFiDeviceClientCopyProperty"); drop = dlsym(lib, "WiFiDeviceClientDisassociate"); network = dlsym(lib, "WiFiDeviceClientCopyCurrentNetwork");
        rest = dlsym(lib, "WiFiManagerClientTemporarilyDisableNetwork");   // iOS rejoins within seconds otherwise; the network stays known
        client = create ? create(kCFAllocatorDefault, 0) : NULL;
    }
    if (!client || !devices || !property || !drop || !network) return 0;
    CFArrayRef all = devices(client); int level = 0;
    if (all && CFArrayGetCount(all)) {
        void *d = (void *)CFArrayGetValueAtIndex(all, 0); CFTypeRef on = network(d);
        if (on) {
            CFTypeRef v = property(d, CFSTR("RSSI"));
            id n = (__bridge id)v; if ([n isKindOfClass:[NSDictionary class]]) n = n[@"RSSI_CTL_AGR"];
            if ([n isKindOfClass:[NSNumber class]]) level = [n intValue];
            if (v) CFRelease(v);
            if (leave) {
                CFStringRef (*ssid)(CFTypeRef) = dlsym(lib, "WiFiNetworkGetSSID");
                CFStringRef sref = ssid ? ssid(on) : NULL; NSString *name = sref ? (__bridge NSString *)sref : nil;
                // Never leave a network the owner picked: they chose it on purpose, like home Wi-Fi while building.
                BOOL mine = listHas(policy(@"wifi"), name, YES);
                // Only leave when the way back is certain.
                if (!mine && rest && name && [name writeToFile:@"/var/jb/var/mobile/btnet.left" atomically:YES encoding:NSUTF8StringEncoding error:nil]) { rest(client, on); drop(d); }
            }
            CFRelease(on);
        }
    }
    if (all) CFRelease(all);
    return level;
}
// The way back: without the Bluetooth internet, a weak Wi-Fi is better than none. The name is kept in a file, so a restart of this service doesn't strand the phone.
static NSString *const LEFT = @"/var/jb/var/mobile/btnet.left";
static void allow(void) {
    NSString *name = [NSString stringWithContentsOfFile:LEFT encoding:NSUTF8StringEncoding error:nil]; if (!name.length) return;
    void *lib = dlopen("/System/Library/PrivateFrameworks/MobileWiFi.framework/MobileWiFi", RTLD_NOW);
    void *(*create)(CFAllocatorRef, int) = dlsym(lib, "WiFiManagerClientCreate"); CFArrayRef (*networks)(void *) = dlsym(lib, "WiFiManagerClientCopyNetworks");
    CFStringRef (*ssid)(CFTypeRef) = dlsym(lib, "WiFiNetworkGetSSID"); void (*enable)(void *, CFTypeRef) = dlsym(lib, "WiFiManagerClientEnableNetwork");
    if (!create || !networks || !ssid || !enable) return;
    void *client = create(kCFAllocatorDefault, 0); CFArrayRef all = client ? networks(client) : NULL; if (!all) return;
    for (CFIndex i = 0; i < CFArrayGetCount(all); i++) {
        CFTypeRef n = CFArrayGetValueAtIndex(all, i);
        if ([(__bridge NSString *)ssid(n) isEqual:name]) enable(client, n);
    }
    CFRelease(all); CFRelease(client); [NSFileManager.defaultManager removeItemAtPath:LEFT error:nil];
}
// Opens a connection through one interface only, to know that it really reaches the internet.
static BOOL reaches(const char *name) {
    int s = socket(AF_INET, SOCK_STREAM, 0), i = if_nametoindex(name); if (s < 0 || !i) { if (s >= 0) close(s); return NO; }
    setsockopt(s, IPPROTO_IP, IP_BOUND_IF, &i, sizeof i); fcntl(s, F_SETFL, O_NONBLOCK);
    struct sockaddr_in a = {.sin_len = sizeof a, .sin_family = AF_INET, .sin_port = htons(443)}; inet_pton(AF_INET, "1.1.1.1", &a.sin_addr);
    BOOL yes = connect(s, (struct sockaddr *)&a, sizeof a) == 0;
    if (!yes && errno == EINPROGRESS) {
        struct pollfd p = {s, POLLOUT, 0}; int e = 1; socklen_t l = sizeof e;
        yes = poll(&p, 1, 4000) == 1 && !getsockopt(s, SOL_SOCKET, SO_ERROR, &e, &l) && !e;
    }
    close(s); return yes;
}
// Reconnect a phone for Bluetooth internet. If the owner picked a phone in the app, use only that one; otherwise any phone.
// The car stereo is never called here: it only carries sound for the main phone, so connecting it would just block the queue.
static void call(id bt) {
    NSArray *want = policy(@"bluetooth");
    BOOL pick = NO; for (id d in [bt pairedDevices]) if (phone(d) && listHas(want, [d name], NO)) pick = YES;   // did they name a phone?
    for (id d in [bt pairedDevices])
        if (phone(d) && ![d connected] && (!pick || listHas(want, [d name], NO))) [d connect];
}
// Ask iOS to rejoin the Wi-Fi the owner picked (known networks only), so a phone waking near home gets on it fast instead of spending hotspot data.
static void joinChosen(void) {
    NSArray *want = policy(@"wifi"); if (!want.count) return;
    void *lib = dlopen("/System/Library/PrivateFrameworks/MobileWiFi.framework/MobileWiFi", RTLD_NOW);
    void *(*create)(CFAllocatorRef, int) = dlsym(lib, "WiFiManagerClientCreate"); CFArrayRef (*networks)(void *) = dlsym(lib, "WiFiManagerClientCopyNetworks");
    CFStringRef (*ssid)(CFTypeRef) = dlsym(lib, "WiFiNetworkGetSSID"); void (*enable)(void *, CFTypeRef) = dlsym(lib, "WiFiManagerClientEnableNetwork");
    if (!create || !networks || !ssid || !enable) return;
    void *client = create(kCFAllocatorDefault, 0); CFArrayRef all = client ? networks(client) : NULL; if (!all) { if (client) CFRelease(client); return; }
    for (CFIndex i = 0; i < CFArrayGetCount(all); i++) {
        CFTypeRef net = CFArrayGetValueAtIndex(all, i); CFStringRef s = ssid(net);
        if (s && listHas(want, (__bridge NSString *)s, YES)) enable(client, net);
    }
    CFRelease(all); CFRelease(client);
}
static void keep(id bt) {
    time_t asked = 0; int weak = 0;
    for (;;) { @autoreleasepool {
        int level = online("en0") && online("en3") && charging() ? wifi(NO) : 0;
        weak = level && level < -75 ? weak + 1 : 0;   // 0 means no Wi-Fi, and a single bad reading doesn't count
        if (weak >= 2 && reaches("en3")) { say([NSString stringWithFormat:@"Wi-Fi is too weak (%d), leaving it for Bluetooth", level]); wifi(YES); weak = 0; }
        if (!online("en3") || !charging()) allow();
        if (online("en3")) say(@"online over Bluetooth");
        else if (online("en0")) {
            say(@"online over Wi-Fi");
            // Calls and texts need the phone even when the internet doesn't.
            if (time(NULL) - asked >= 60 && charging() && [bt available] && [bt enabled]) { asked = time(NULL); call(bt); }
        }
        else if (!charging()) say(@"not charging, waiting");
        else if (![bt available] || ![bt enabled]) say(@"Bluetooth is off");
        else {
            say(@"offline, reconnecting");
            joinChosen();   // the owner's Wi-Fi...
            call(bt);       // ...and the phone for Bluetooth internet
            for (int i = 0; i < 20 && !online("en3") && !online("en0"); i++) spin(0.5);
            if (online("en3") || online("en0")) continue;
        }
        spin(5);
    } }
}
int main(int n, char **v) { @autoreleasepool {
    if (n > 1 && !strcmp(v[1], "power")) return charging() ? 0 : 1;   // for scripts: 0 while charging
    if (n > 1 && (!strcmp(v[1], "wifi") || !strcmp(v[1], "leave-wifi"))) {
        printf("Wi-Fi signal %d, Bluetooth internet %s\n", wifi(NO), reaches("en3") ? "works" : "doesn't work");
        if (v[1][0] == 'l') wifi(YES);
        return 0;
    }
    if (n > 1 && !strcmp(v[1], "allow-wifi")) { allow(); return 0; }
    setvbuf(stdout, NULL, _IOLBF, 0);
    dlopen("/System/Library/PrivateFrameworks/BluetoothManager.framework/BluetoothManager", RTLD_NOW);
    id bt = [NSClassFromString(@"BluetoothManager") sharedInstance];
    for (int i = 0; i < 20 && ![bt available]; i++) spin(0.25);
    printf("bluetooth ready %d, on %d\n", [bt available], [bt enabled]);
    NSArray *all = [bt pairedDevices];
    for (id d in all) printf("paired: %s, connected %d%s\n", [d name].UTF8String, [d connected], phone(d) ? ", phone" : "");
    if (n > 1 && !strcmp(v[1], "keep")) keep(bt);
    if (n > 1 && !strcmp(v[1], "disconnect")) { for (id d in all) [d disconnect]; spin(3); }
    if (n > 1 && !strcmp(v[1], "connect")) {
        joinChosen(); call(bt);
        for (int i = 0; i < 40 && !if_nametoindex("en3"); i++) spin(0.5);
        for (id d in all) printf("now: %s, connected %d\n", [d name].UTF8String, [d connected]);
    }
    printf("bluetooth internet link: %s\n", if_nametoindex("en3") ? "up" : "down");
} }
