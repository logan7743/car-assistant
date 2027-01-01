// Keeps the phone from sleeping while a condition you choose holds, so it stays reachable and its internet link stays up.
// Replaces the old hardcoded "awake only while charging" rule with a policy you configure.
//
//   staywake now    print what the phone is on right now (charger, Wi-Fi name, connected Bluetooth) and whether it would stay awake
//   staywake json   the same, as one line of JSON (for the Car app's settings page, through the brain)
//   staywake keep   run forever: hold the screen awake while the policy matches, let iOS sleep normally when it doesn't
//
// Policy file: ~/assistant/awake-policy.json (re-read every few seconds, so edits apply without a restart)
//   {
//     "charging": true,                      // stay awake whenever it's on power
//     "bluetooth": ["Car stereo"],           // ...or connected to any of these Bluetooth devices (name match, case-insensitive)
//     "wifi": ["Home-5G"],                   // ...or on any of these Wi-Fi networks (exact SSID, case-insensitive)
//     "sleepDelaySeconds": 180               // wait this long after the last match before letting it sleep (a cable that slips out doesn't count)
//   }
// Missing file or empty lists => the old behaviour: awake only while charging.
#import <Foundation/Foundation.h>
#import <dlfcn.h>

// --- IOKit power assertion (IOKit is linked; these aren't in the iOS SDK headers) ---
typedef uint32_t IOPMAssertionID;
extern int IOPMAssertionCreateWithName(CFStringRef type, uint32_t level, CFStringRef name, IOPMAssertionID *out);
extern int IOPMAssertionRelease(IOPMAssertionID id);
// Actively resets the display idle timer (and turns the screen on), like a tap. On iOS the passive
// PreventUserIdleDisplaySleep assertion doesn't reliably keep the backlight lit; poking this each loop does.
extern int IOPMAssertionDeclareUserActivity(CFStringRef name, int userType, IOPMAssertionID *out);
#define ASSERT_DISPLAY CFSTR("PreventUserIdleDisplaySleep")
#define LEVEL_ON 255

@interface NSObject (BT)
+ (id)sharedInstance; - (BOOL)available; - (BOOL)enabled; - (NSArray *)pairedDevices; - (NSString *)name; - (BOOL)connected;
@end

static void spin(double s) { [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:s]]; }

static BOOL charging(void) {
    static CFTypeRef (*info)(void); static CFStringRef (*source)(CFTypeRef);
    if (!info) {
        void *io = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW);
        info = dlsym(io, "IOPSCopyPowerSourcesInfo"); source = dlsym(io, "IOPSGetProvidingPowerSourceType");
    }
    if (!info || !source) return NO;
    CFTypeRef i = info(); if (!i) return NO;
    CFStringRef s = source(i); BOOL yes = s && CFEqual(s, CFSTR("AC Power"));
    CFRelease(i); return yes;
}

// The SSID of the Wi-Fi this phone is on, or nil.
static NSString *currentWifi(void) {
    static void *lib, *client; static CFArrayRef (*devices)(void *); static CFTypeRef (*network)(void *); static CFStringRef (*ssid)(CFTypeRef);
    if (!lib) {
        lib = dlopen("/System/Library/PrivateFrameworks/MobileWiFi.framework/MobileWiFi", RTLD_NOW);
        void *(*create)(CFAllocatorRef, int) = dlsym(lib, "WiFiManagerClientCreate");
        devices = dlsym(lib, "WiFiManagerClientCopyDevices"); network = dlsym(lib, "WiFiDeviceClientCopyCurrentNetwork"); ssid = dlsym(lib, "WiFiNetworkGetSSID");
        client = create ? create(kCFAllocatorDefault, 0) : NULL;
    }
    if (!client || !devices || !network || !ssid) return nil;
    CFArrayRef all = devices(client); NSString *out = nil;
    if (all && CFArrayGetCount(all)) {
        CFTypeRef on = network((void *)CFArrayGetValueAtIndex(all, 0));
        if (on) { CFStringRef s = ssid(on); if (s) out = [(__bridge NSString *)s copy]; CFRelease(on); }
    }
    if (all) CFRelease(all);
    return out;
}

static id bluetooth(void) {
    static id bt;
    if (!bt) {
        dlopen("/System/Library/PrivateFrameworks/BluetoothManager.framework/BluetoothManager", RTLD_NOW);
        bt = [NSClassFromString(@"BluetoothManager") sharedInstance];
        for (int i = 0; i < 12 && ![bt available]; i++) spin(0.25);   // the manager needs a moment to reach bluetoothd before it lists devices
    }
    return bt && [bt available] ? bt : nil;
}
static BOOL bluetoothOn(void) { id bt = bluetooth(); return bt && [bt enabled]; }
// Names of the Bluetooth devices connected right now.
static NSArray<NSString *> *connectedBluetooth(void) {
    id bt = bluetooth(); NSMutableArray *names = [NSMutableArray array];
    if (bt && [bt enabled])
        for (id d in [bt pairedDevices])
            if ([d connected] && [d name]) [names addObject:[d name]];
    return names;
}
// Every Bluetooth device this phone has paired, connected or not, so the car stereo can be chosen from the couch.
static NSArray<NSString *> *pairedBluetooth(void) {
    id bt = bluetooth(); NSMutableArray *names = [NSMutableArray array];
    if (bt) for (id d in [bt pairedDevices]) { NSString *n = [d name]; if (n.length && ![names containsObject:n]) [names addObject:n]; }
    return names;
}
// Every Wi-Fi network this phone remembers, so a network can be chosen without being on it now.
static NSArray<NSString *> *knownWifi(void) {
    static void *lib, *client; static CFArrayRef (*networks)(void *); static CFStringRef (*ssid)(CFTypeRef);
    if (!lib) {
        lib = dlopen("/System/Library/PrivateFrameworks/MobileWiFi.framework/MobileWiFi", RTLD_NOW);
        void *(*create)(CFAllocatorRef, int) = dlsym(lib, "WiFiManagerClientCreate");
        networks = dlsym(lib, "WiFiManagerClientCopyNetworks"); ssid = dlsym(lib, "WiFiNetworkGetSSID");
        client = create ? create(kCFAllocatorDefault, 0) : NULL;
    }
    NSMutableArray *out = [NSMutableArray array];
    if (client && networks && ssid) {
        CFArrayRef all = networks(client);
        if (all) {
            for (CFIndex i = 0; i < CFArrayGetCount(all); i++) {
                CFStringRef s = ssid(CFArrayGetValueAtIndex(all, i));
                if (s) { NSString *n = (__bridge NSString *)s; if (n.length && ![out containsObject:n]) [out addObject:n]; }
            }
            CFRelease(all);
        }
    }
    return out;
}

static id policy(void) {
    NSData *d = [NSData dataWithContentsOfFile:@"/var/jb/var/mobile/assistant/awake-policy.json"];
    id j = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
    return [j isKindOfClass:[NSDictionary class]] ? j : @{};
}

static BOOL listHas(id list, NSString *value, BOOL exact) {
    if (![list isKindOfClass:[NSArray class]] || !value) return NO;
    NSString *v = value.lowercaseString;
    for (id e in list) {
        if (![e isKindOfClass:[NSString class]]) continue;
        NSString *want = [e lowercaseString];
        if (!want.length) continue;
        if (exact ? [v isEqualToString:want] : ([v isEqualToString:want] || [v containsString:want])) return YES;
    }
    return NO;
}

// Evaluate the policy. reason (optional) is filled with a short human explanation.
static BOOL shouldStayAwake(NSString **reason) {
    id p = policy();
    id wantCharge = p[@"charging"]; BOOL chargeRule = wantCharge == nil ? YES : [wantCharge boolValue];
    if (chargeRule && charging()) { if (reason) *reason = @"on charger"; return YES; }
    NSString *ssid = currentWifi();
    if (listHas(p[@"wifi"], ssid, YES)) { if (reason) *reason = [NSString stringWithFormat:@"on Wi-Fi \"%@\"", ssid]; return YES; }
    for (NSString *name in connectedBluetooth())
        if (listHas(p[@"bluetooth"], name, NO)) { if (reason) *reason = [NSString stringWithFormat:@"Bluetooth \"%@\" connected", name]; return YES; }
    if (reason) *reason = @"no condition matched";
    return NO;
}

static void report(void) {
    NSString *ssid = currentWifi(); NSArray *bt = connectedBluetooth(); NSString *why = nil; BOOL awake = shouldStayAwake(&why);
    printf("charging:   %s\n", charging() ? "yes" : "no");
    printf("wifi:       %s\n", ssid.length ? ssid.UTF8String : "(none)");
    printf("bluetooth:  %s\n", bt.count ? [[bt componentsJoinedByString:@", "] UTF8String] : "(none connected)");
    printf("stay awake: %s (%s)\n", awake ? "YES" : "no", why.UTF8String);
    id p = policy();
    printf("policy:     charging=%s wifi=%s bluetooth=%s\n",
        (p[@"charging"] == nil || [p[@"charging"] boolValue]) ? "on" : "off",
        [[(p[@"wifi"] ?: @[]) componentsJoinedByString:@"|"] UTF8String],
        [[(p[@"bluetooth"] ?: @[]) componentsJoinedByString:@"|"] UTF8String]);
}

static void jsonReport(void) {
    NSString *ssid = currentWifi(); NSArray *bt = connectedBluetooth(); NSString *why = nil; BOOL awake = shouldStayAwake(&why);
    NSData *d = [NSJSONSerialization dataWithJSONObject:@{
        @"charging": @(charging()), @"wifi": ssid ?: @"", @"bluetooth": bt, @"awake": @(awake), @"reason": why ?: @"",
        @"knownWifi": knownWifi(), @"pairedBluetooth": pairedBluetooth(), @"bluetoothOn": @(bluetoothOn())
    } options:0 error:nil];
    fwrite(d.bytes, 1, d.length, stdout); printf("\n");
}

static void say(NSString *s) {
    static NSString *last; if ([s isEqual:last]) return; last = [s copy];
    time_t t = time(NULL); char b[32]; strftime(b, sizeof b, "%m-%d %H:%M:%S", localtime(&t));
    printf("%s %s\n", b, s.UTF8String); fflush(stdout);
}

static void keep(void) {
    IOPMAssertionID held = 0, activity = 0; BOOL holding = NO; time_t lastMatch = 0;
    for (;;) { @autoreleasepool {
        NSString *why = nil; BOOL want = shouldStayAwake(&why);
        if (want) lastMatch = time(NULL);
        int delay = [policy()[@"sleepDelaySeconds"] intValue]; if (delay <= 0) delay = 180;
        BOOL shouldHold = want || (holding && time(NULL) - lastMatch < delay);
        if (shouldHold && !holding) {
            if (IOPMAssertionCreateWithName(ASSERT_DISPLAY, LEVEL_ON, CFSTR("Car staying awake"), &held) == 0) { holding = YES; say([NSString stringWithFormat:@"staying awake: %@", why]); }
            else say(@"could not take the display-awake assertion");
        } else if (!shouldHold && holding) {
            IOPMAssertionRelease(held); held = 0; holding = NO; say(@"letting it sleep now (no condition)");
        } else if (holding && !want) {
            say([NSString stringWithFormat:@"grace: sleeping in %lds unless a condition returns", (long)(delay - (time(NULL) - lastMatch))]);
        }
        // Passive assertion isn't enough on iOS: actively poke the idle timer each loop so the backlight stays lit under any app.
        if (shouldHold) IOPMAssertionDeclareUserActivity(CFSTR("Car staying awake"), 0, &activity);
        spin(5);
    } }
}

int main(int argc, char **argv) { @autoreleasepool {
    NSString *cmd = argc > 1 ? @(argv[1]) : @"now";
    if ([cmd isEqual:@"keep"]) keep();
    else if ([cmd isEqual:@"now"]) report();
    else if ([cmd isEqual:@"json"]) jsonReport();
    else { fprintf(stderr, "staywake now | json | keep\n"); return 2; }
    return 0;
} }
