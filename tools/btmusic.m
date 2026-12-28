// Sees and controls whatever is playing on the paired main phone, in any app, over Bluetooth (Apple Media Service).
// btmusic status | play | pause | next | previous | forward | back | shuffle | repeat | like
// Prints one JSON object: what the phone said is playing, and which commands the current app accepts.
// btmusic watch : stays connected, prints a line at every change, and takes commands on standard input, one per line.
#import <Foundation/Foundation.h>
#import <CoreBluetooth/CoreBluetooth.h>
#define ID(s) [CBUUID UUIDWithString:@s]
#define SERVICE ID("89D3502B-0F36-433A-8EF4-C502AD55F8DC")
#define COMMAND ID("9B3C81D8-57B1-4A8A-B8DF-0E56F7CA51C2")
#define UPDATE ID("2F7CABCE-808D-411F-9A0C-BB92BA96C102")
@interface NSObject (Classic)
- (id)initWithQueue:(id)q options:(id)o; - (id)retrievePairedPeersWithOptions:(id)o; - (id)identifier;
@end
static NSArray *names;
static BOOL watching;
@interface Music : NSObject <CBCentralManagerDelegate, CBPeripheralDelegate>
@property CBPeripheral *phone; @property CBCharacteristic *command; @property NSString *wanted, *problem;
@property NSMutableDictionary *info; @property NSArray *accepts; @property BOOL sent; @property int subscribed; @property NSUUID *who; @property BOOL due;
- (void)show;
@end
@implementation Music
- (void)centralManagerDidUpdateState:(CBCentralManager *)c {
    if (c.state != CBManagerStatePoweredOn) return;
    self.phone = [c retrievePeripheralsWithIdentifiers:@[self.who]].firstObject;
    if (!self.phone) { self.problem = @"main phone not found"; return; }
    self.phone.delegate = self; [c connectPeripheral:self.phone options:nil];
}
- (void)centralManager:(CBCentralManager *)c didConnectPeripheral:(CBPeripheral *)p { [p discoverServices:@[SERVICE]]; }
- (void)centralManager:(CBCentralManager *)c didDisconnectPeripheral:(CBPeripheral *)p error:(NSError *)e {
    [self.info removeAllObjects]; self.accepts = nil; self.command = nil; self.subscribed = 0; self.info[@"connected"] = @NO; [self show];
    if (watching) [c connectPeripheral:p options:nil];   // waits until the phone is back in range
}
- (void)centralManager:(CBCentralManager *)c didFailToConnectPeripheral:(CBPeripheral *)p error:(NSError *)e { self.problem = e.localizedDescription; }
- (void)peripheral:(CBPeripheral *)p didDiscoverServices:(NSError *)e {
    if (!p.services.count) self.problem = e.localizedDescription ?: @"music service not offered";
    for (CBService *s in p.services) [p discoverCharacteristics:@[COMMAND, UPDATE] forService:s];
}
- (void)peripheral:(CBPeripheral *)p didDiscoverCharacteristicsForService:(CBService *)s error:(NSError *)e {
    for (CBCharacteristic *c in s.characteristics) { if ([c.UUID isEqual:COMMAND]) self.command = c; [p setNotifyValue:YES forCharacteristic:c]; }
}
- (void)peripheral:(CBPeripheral *)p didUpdateNotificationStateForCharacteristic:(CBCharacteristic *)c error:(NSError *)e {
    if (e) { self.problem = e.localizedDescription; return; }
    self.subscribed++;
    if ([c.UUID isEqual:UPDATE]) for (NSArray *ask in @[@[@0, @0, @1, @2], @[@1, @0, @1, @2, @3], @[@2, @0, @1, @2, @3]]) {   // player, queue, track
        uint8_t b[8]; int n = 0; for (NSNumber *x in ask) b[n++] = x.intValue;
        [p writeValue:[NSData dataWithBytes:b length:n] forCharacteristic:c type:CBCharacteristicWriteWithResponse];
    }
}
- (void)peripheral:(CBPeripheral *)p didWriteValueForCharacteristic:(CBCharacteristic *)c error:(NSError *)e {
    if (e) self.info[[c.UUID isEqual:COMMAND] ? @"command_error" : @"error"] = e.localizedDescription;
}
- (void)peripheral:(CBPeripheral *)p didUpdateValueForCharacteristic:(CBCharacteristic *)c error:(NSError *)e {
    const uint8_t *b = c.value.bytes; NSUInteger n = c.value.length;
    if ([c.UUID isEqual:COMMAND]) {
        NSMutableArray *a = [NSMutableArray array]; for (NSUInteger i = 0; i < n; i++) if (b[i] < names.count) [a addObject:names[b[i]]];
        self.accepts = a; [self show]; return;
    }
    if (n < 3) return;
    NSArray *keys = @[@[@"app", @"playback", @"volume"], @[@"queue_index", @"queue_count", @"shuffle", @"repeat"], @[@"artist", @"album", @"title", @"seconds"]];
    if (b[0] < 3 && b[1] < [keys[b[0]] count]) self.info[keys[b[0]][b[1]]] = [[NSString alloc] initWithBytes:b + 3 length:n - 3 encoding:NSUTF8StringEncoding] ?: @"";
    self.info[@"connected"] = @YES; [self show];
}
- (void)send:(NSString *)what {
    if (!self.command || ![names containsObject:what]) return;
    uint8_t b = [names indexOfObject:what]; [self.phone writeValue:[NSData dataWithBytes:&b length:1] forCharacteristic:self.command type:CBCharacteristicWriteWithResponse];
}
- (NSString *)json {
    NSMutableDictionary *d = [self.info mutableCopy]; NSArray *play = [d[@"playback"] componentsSeparatedByString:@","];   // state, speed, seconds elapsed
    if (play.count == 3) { d[@"state"] = @[@"paused", @"playing", @"rewinding", @"fast forwarding"][MIN(3, MAX(0, [play[0] intValue]))]; d[@"elapsed"] = play[2]; }
    [d removeObjectForKey:@"playback"]; d[@"accepts"] = self.accepts ?: @[]; if (self.sent) d[@"sent"] = self.wanted; if (self.problem) d[@"problem"] = self.problem;
    return [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:d options:NSJSONWritingSortedKeys error:nil] encoding:NSUTF8StringEncoding];
}
- (void)show {   // title, artist and state arrive one by one, so wait a moment and print them together
    if (!watching || self.due) return;
    self.due = YES; dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 300 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ self.due = NO; puts(self.json.UTF8String); });
}
@end
int main(int n, char **v) { @autoreleasepool {
    setvbuf(stdout, NULL, _IOLBF, 0);
    names = @[@"play", @"pause", @"toggle", @"next", @"previous", @"volume_up", @"volume_down", @"repeat", @"shuffle", @"forward", @"back", @"like", @"dislike", @"bookmark"];
    NSString *want = n > 1 ? @(v[1]) : @"status";
    watching = [want isEqual:@"watch"];
    if (!watching && ![want isEqual:@"status"] && ![names containsObject:want]) return fprintf(stderr, "btmusic status | %s\n", [names componentsJoinedByString:@" | "].UTF8String), 2;
    NSRunLoop *loop = NSRunLoop.mainRunLoop; void (^wait)(double) = ^(double s) { [loop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:s]]; };
    id classic = [[NSClassFromString(@"CBClassicManager") alloc] initWithQueue:nil options:@{}]; id peer = nil;
    for (int i = 0; i < 12 && !peer; i++) { wait(0.25); peer = [[classic retrievePairedPeersWithOptions:@{}] firstObject]; }
    Music *m = [Music new]; m.info = [NSMutableDictionary dictionary]; m.wanted = want; m.who = [peer identifier];
    if (!m.who) return puts("{\"problem\":\"no paired phone\"}"), 1;
    __unused CBCentralManager *c = [[CBCentralManager alloc] initWithDelegate:m queue:nil];
    if (watching) {
        dispatch_source_t in = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, 0, 0, dispatch_get_main_queue());
        dispatch_source_set_event_handler(in, ^{
            char b[256]; ssize_t got = read(0, b, sizeof b - 1); if (got <= 0) exit(0);   // whoever started this is gone
            b[got] = 0; for (NSString *l in [@(b) componentsSeparatedByString:@"\n"]) if (l.length) [m send:l];
        });
        dispatch_resume(in);
        // A reconnect can hang for good after the phone was away. Whoever started this starts it again, which always works.
        __block int idle = 0;
        [NSTimer scheduledTimerWithTimeInterval:15 repeats:YES block:^(NSTimer *t) { idle = m.subscribed >= 2 ? 0 : idle + 1; if (idle >= 4) exit(1); }];
        [loop run];
    }
    for (int i = 0; i < 60 && !m.problem && !(m.subscribed >= 2 && m.accepts); i++) wait(0.2);
    if (!m.problem) wait(0.8);
    if (!m.problem && ![want isEqual:@"status"]) {
        if (!m.command) m.problem = @"no control channel";
        else if (m.accepts && ![m.accepts containsObject:want]) m.problem = [NSString stringWithFormat:@"the current app doesn't accept %@", want];
        else { [m send:want]; m.sent = YES; wait(1.6); }
    }
    puts(m.json.UTF8String);
    return m.problem ? 1 : 0;
} }
