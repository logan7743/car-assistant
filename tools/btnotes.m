// Watches the paired main phone's notifications over Bluetooth (Apple Notification Center Service), for chosen apps only.
// btnotes com.tencent.xin [other.app ...] : prints {"app","title","message"} for each new one, and {"connected":...} for the link.
// It asks which app a notification belongs to first, and never requests the words of any app that isn't named.
#import <Foundation/Foundation.h>
#import <CoreBluetooth/CoreBluetooth.h>
#define ID(s) [CBUUID UUIDWithString:@s]
#define SERVICE ID("7905F431-B5CE-4E99-A40F-4B1E122D00D0")
#define SOURCE ID("9FBF120D-6301-42D9-8C58-25E699A21DBD")
#define CONTROL ID("69D1D8F3-45E1-49A8-9821-9BBDFDAAD9D9")
#define DATA ID("22EAC6E9-24D6-4BB5-BE44-B36ACE7C7BFB")
@interface NSObject (Classic)
- (id)initWithQueue:(id)q options:(id)o; - (id)retrievePairedPeersWithOptions:(id)o; - (id)identifier;
@end
static void line(NSDictionary *d) { puts([[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:d options:NSJSONWritingSortedKeys error:nil] encoding:NSUTF8StringEncoding].UTF8String); }
@interface Notes : NSObject <CBCentralManagerDelegate, CBPeripheralDelegate>
@property CBPeripheral *phone; @property CBCharacteristic *control; @property NSUUID *who; @property NSSet *apps; @property NSMutableData *got; @property int subscribed;
@end
@implementation Notes
- (void)centralManagerDidUpdateState:(CBCentralManager *)c {
    if (c.state != CBManagerStatePoweredOn) return;
    self.phone = [c retrievePeripheralsWithIdentifiers:@[self.who]].firstObject;
    if (!self.phone) return line(@{@"problem": @"main phone not found"});
    self.phone.delegate = self; [c connectPeripheral:self.phone options:nil];
}
- (void)centralManager:(CBCentralManager *)c didConnectPeripheral:(CBPeripheral *)p { self.got = [NSMutableData data]; self.subscribed = 0; [p discoverServices:@[SERVICE]]; }
- (void)centralManager:(CBCentralManager *)c didDisconnectPeripheral:(CBPeripheral *)p error:(NSError *)e { line(@{@"connected": @NO}); [c connectPeripheral:p options:nil]; }
- (void)peripheral:(CBPeripheral *)p didDiscoverServices:(NSError *)e {
    if (!p.services.count) line(@{@"problem": e.localizedDescription ?: @"notifications not offered"});
    for (CBService *s in p.services) [p discoverCharacteristics:nil forService:s];
}
- (void)peripheral:(CBPeripheral *)p didDiscoverCharacteristicsForService:(CBService *)s error:(NSError *)e {
    CBCharacteristic *source = nil, *data = nil;
    for (CBCharacteristic *c in s.characteristics) { if ([c.UUID isEqual:CONTROL]) self.control = c; if ([c.UUID isEqual:SOURCE]) source = c; if ([c.UUID isEqual:DATA]) data = c; }
    if (data) [p setNotifyValue:YES forCharacteristic:data];
    if (source) [p setNotifyValue:YES forCharacteristic:source];
}
- (void)peripheral:(CBPeripheral *)p didUpdateNotificationStateForCharacteristic:(CBCharacteristic *)c error:(NSError *)e {
    if (e) return line(@{@"problem": e.localizedDescription});
    if (++self.subscribed == 2) line(@{@"connected": @YES});
}
- (void)ask:(const uint8_t *)uid words:(BOOL)words {
    NSMutableData *d = [NSMutableData dataWithBytes:"\0" length:1]; [d appendBytes:uid length:4];
    if (words) [d appendBytes:"\x01\x40\x00\x03\xf4\x01" length:6]; else [d appendBytes:"\0" length:1];   // title up to 64 bytes and message up to 500, or the app's name
    [self.phone writeValue:d forCharacteristic:self.control type:CBCharacteristicWriteWithResponse];
}
- (void)peripheral:(CBPeripheral *)p didUpdateValueForCharacteristic:(CBCharacteristic *)c error:(NSError *)e {
    const uint8_t *b = c.value.bytes; NSUInteger n = c.value.length;
    if ([c.UUID isEqual:SOURCE]) { static BOOL told; if (!told) { told = YES; line(@{@"working": @YES}); }   // proof that the feed works, without saying what arrived
        if (n >= 8 && b[0] == 0 && !(b[1] & 4)) [self ask:b + 4 words:NO]; return; }   // new, and not from before we connected
    if (![c.UUID isEqual:DATA]) return;
    // Answers come in pieces: 0, which notification (4), then attribute, length (2), text.
    if (self.got.length > 1200) self.got.length = 0;
    [self.got appendData:c.value]; b = self.got.bytes; n = self.got.length;
    if (n < 8) return;
    NSMutableDictionary *parts = [NSMutableDictionary dictionary]; NSUInteger i = 5, want = b[5] == 0 ? 1 : 2;
    while (parts.count < want) {
        if (i + 3 > n) return; NSUInteger size = b[i + 1] | b[i + 2] << 8; if (i + 3 + size > n) return;
        parts[@(b[i])] = [[NSString alloc] initWithBytes:b + i + 3 length:size encoding:NSUTF8StringEncoding] ?: @""; i += 3 + size;
    }
    uint8_t uid[4]; memcpy(uid, b + 1, 4); NSNumber *key = @(*(uint32_t *)uid); [self.got replaceBytesInRange:NSMakeRange(0, i) withBytes:0 length:0];
    static NSMutableDictionary *asked; asked = asked ?: [NSMutableDictionary dictionary];
    if (want == 1) { if ([self.apps containsObject:parts[@0]]) { asked[key] = parts[@0]; [self ask:uid words:YES]; } }
    else if (asked[key]) { line(@{@"app": asked[key], @"title": parts[@1] ?: @"", @"message": parts[@3] ?: @""}); [asked removeObjectForKey:key]; }
}
@end
int main(int n, char **v) { @autoreleasepool {
    setvbuf(stdout, NULL, _IOLBF, 0); if (n < 2) return fprintf(stderr, "btnotes <app id> ...\n"), 2;
    id classic = [[NSClassFromString(@"CBClassicManager") alloc] initWithQueue:nil options:@{}]; id peer = nil;
    for (int i = 0; i < 12 && !peer; i++) { [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.25]]; peer = [[classic retrievePairedPeersWithOptions:@{}] firstObject]; }
    Notes *w = [Notes new]; w.who = [peer identifier]; if (!w.who) return line(@{@"problem": @"no paired phone"}), 1;
    NSMutableSet *apps = [NSMutableSet set]; for (int i = 1; i < n; i++) [apps addObject:@(v[i])]; w.apps = apps;
    __unused CBCentralManager *c = [[CBCentralManager alloc] initWithDelegate:w queue:nil];
    dispatch_source_t in = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler(in, ^{ char b[64]; if (read(0, b, sizeof b) <= 0) exit(0); }); dispatch_resume(in);   // whoever started this is gone
    [NSRunLoop.mainRunLoop run];
} return 0; }
