// Calls and texts through the paired main phone, acting as a car would over Bluetooth. Nothing is needed on that phone except,
// for texts, turning on Settings > Bluetooth > (i) next to this phone > Show Message Notifications.
//   btphone status | call <number> | answer | hangup
//   btphone messages [inbox|sent] [count] | read <handle> | text <number>   (the message itself comes on standard input)
//   btphone contacts   (every name with its numbers; needs Sync Contacts, on the same page of that phone's settings)
//   btphone serve : stays connected as the hands-free device, one JSON request per line in, answers and call events out
// Prints one JSON object. Phone numbers and messages are never logged.
#import <CoreBluetooth/CoreBluetooth.h>
#import <Foundation/Foundation.h>
#import "mainphone.h"
#import <fcntl.h>
#import <sys/file.h>
#import <sys/socket.h>
enum { HANDSFREE = 8, MESSAGES = 2, PHONEBOOK = 13 };   // channels an iPhone lists in its service directory
@interface NSObject (Classic)
- (id)initWithQueue:(id)q options:(id)o; - (long)internalState; - (void)connectPeer:(id)p options:(id)o;
- (void)setConnectL2CAPCallback:(id)b; - (void)openL2CAPChannel:(unsigned short)p; - (void)closeL2CAPChannel:(unsigned short)p; - (int)socketFD;
@end
static void spin(double s) { [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:s]]; }
static void finish(NSDictionary *d) {
    puts([[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:d options:NSJSONWritingSortedKeys error:nil] encoding:NSUTF8StringEncoding].UTF8String);
}

// MARK: serial link (RFCOMM). bluetoothd offers no client for it, but it does open the raw channel underneath.
@interface Channel : NSObject @property int line; @property long credits, taken; @property NSMutableData *got; @property BOOL open; @end
@implementation Channel @end
static int sock = -1, answered = -1, answer; static NSMutableData *raw; static NSMutableDictionary<NSNumber *, Channel *> *channels;
static Channel *hands, *msgs, *book, *with;   // `with`: whichever of the last two is being talked to
static uint8_t crc(const uint8_t *p, int n) { uint8_t f = 0xff; while (n--) { f ^= *p++; for (int i = 0; i < 8; i++) f = f & 1 ? (f >> 1) ^ 0xe0 : f >> 1; } return 0xff - f; }
static void frame(int to, int control, const uint8_t *p, int n, int grant) {
    uint8_t b[600]; int l = 0; b[l++] = to << 2 | 3; b[l++] = control;
    if (n > 127) { b[l++] = n << 1 & 0xff; b[l++] = n >> 7; } else b[l++] = n << 1 | 1;
    if (grant >= 0) b[l++] = grant;
    if (n) { memcpy(b + l, p, n); l += n; }
    b[l] = crc(b, (control & 0xef) == 0xef ? 2 : 3); send(sock, b, l + 1, 0);
    usleep(25000);   // frames written back to back get merged into one packet, and the main phone ignores all but the first
}
static BOOL pump(double s) {   // reads once; NO when the link is closed
    struct timeval t = {(int)s, (s - (int)s) * 1e6}; fd_set r; FD_ZERO(&r); FD_SET(sock, &r);
    if (select(sock + 1, &r, 0, 0, &t) <= 0) return YES;
    uint8_t b[4096]; ssize_t n = recv(sock, b, sizeof b, 0); if (n <= 0) return NO;
    [raw appendBytes:b length:n];
    for (;;) {
        const uint8_t *x = raw.bytes; int have = (int)raw.length; if (have < 4) break;
        int from = x[0] >> 2, control = x[1], head = 3, len = x[2] >> 1; if (!(x[2] & 1)) { len |= x[3] << 7; head = 4; }
        int extra = control == 0xff && from; if (have < head + extra + len + 1) break;
        const uint8_t *q = x + head + extra; Channel *c = channels[@(from)]; if (extra) c.credits += x[head];
        if ((control & 0xef) != 0xef) { answered = from; answer = control & ~0x10; if (answer == 0x43) { frame(from, 0x73, 0, 0, -1); channels[@(from)].open = NO; } }
        else if (!from) { if (len >= 4 && len <= 16 && q[0] == 0xe3) { uint8_t m[16]; memcpy(m, q, len); m[0] = 0xe1; frame(0, 0xef, m, len, -1); } }
        else if (c && len) { [c.got appendBytes:q length:len]; if (++c.taken >= 60) { frame(from, 0xff, 0, 0, (int)c.taken); c.taken = 0; } }
        [raw replaceBytesInRange:NSMakeRange(0, head + extra + len + 1) withBytes:0 length:0];
    }
    return YES;
}
static BOOL until(double s, BOOL (^done)(void)) {
    double end = CFAbsoluteTimeGetCurrent() + s;
    while (!done()) { double left = end - CFAbsoluteTimeGetCurrent(); if (left <= 0 || !pump(MIN(left, 0.5))) return done(); }
    return YES;
}
static BOOL ask(int to) { answered = -1; frame(to, 0x3f, 0, 0, -1); return until(8, ^{ return (BOOL)(answered == to); }) && answer == 0x63; }
static id peer;
static NSString *link_(void) {
    raw = [NSMutableData data]; channels = [NSMutableDictionary dictionary];
    id classic = [[NSClassFromString(@"CBClassicManager") alloc] initWithQueue:nil options:@{}];
    for (int i = 0; i < 12 && !peer; i++) { spin(0.25); peer = mainPhone(classic); }
    if (!peer) return @"no paired phone";
    static __unused id keep; keep = classic; __block id opened = nil; [peer setConnectL2CAPCallback:^(id a, id b, id c) { opened = a; }];
    if ([peer internalState] != 2) { [classic connectPeer:peer options:@{}]; for (int i = 0; i < 16 && [peer internalState] != 2; i++) spin(0.25); }
    if ([peer internalState] != 2) return @"the main phone isn't connected over Bluetooth";
    [peer openL2CAPChannel:(unsigned short)3]; for (int i = 0; i < 40 && !opened; i++) spin(0.2);
    if (!opened || (sock = [opened socketFD]) < 0) return @"the main phone didn't open a link";
    keep = @[classic, opened]; fcntl(sock, F_SETFL, fcntl(sock, F_GETFL) & ~O_NONBLOCK);
    return ask(0) ? nil : @"the main phone refused the link";
}
static Channel *open_(int number) {   // nil when refused
    Channel *c = [Channel new]; c.line = number << 1; c.got = [NSMutableData data]; channels[@(c.line)] = c;
    uint8_t want[] = {0x83, 0x11, c.line, 0xf0, 0, 0, 0xf4, 0x01, 0, 7}; frame(0, 0xef, want, 10, -1);
    double t = CFAbsoluteTimeGetCurrent() + 0.4; while (CFAbsoluteTimeGetCurrent() < t) pump(0.1);
    if (!ask(c.line)) return nil;
    uint8_t ready[] = {0xe3, 0x05, c.line << 2 | 3, 0x8d}; frame(0, 0xef, ready, 4, -1); c.credits = 0; frame(c.line, 0xff, 0, 0, 200);
    until(2, ^{ return (BOOL)(c.credits > 0); }); c.open = YES;
    return c;
}
static void shut(Channel *c) { if (c.open) { frame(c.line, 0x53, 0, 0, -1); pump(0.3); c.open = NO; } }
static void logout(void);
static void close_(void) { if (sock < 0) return; for (Channel *c in @[msgs ?: [Channel new], book ?: [Channel new]]) if (c.open) { with = c; logout(); shut(c); } shut(hands); frame(0, 0x53, 0, 0, -1); pump(0.3); close(sock); [peer closeL2CAPChannel:(unsigned short)3]; spin(0.3); }
static void put(Channel *c, NSData *d) {
    for (NSUInteger i = 0; i < d.length; i += 400) {
        until(3, ^{ return (BOOL)(c.credits > 0); }); c.credits--;
        frame(c.line, 0xef, (const uint8_t *)d.bytes + i, (int)MIN(400, d.length - i), -1);
    }
}

// MARK: calls (Hands-Free Profile)
static BOOL changed;   // the main phone reported something about a call by itself
static NSString *at(NSString *command, double wait) {
    if ([[[NSString alloc] initWithData:hands.got encoding:NSISOLatin1StringEncoding] rangeOfString:@"RING|\\+CCWA|\\+CIEV: *[2-7]," options:NSRegularExpressionSearch].length) changed = YES;
    hands.got.length = 0; put(hands, [[command stringByAppendingString:@"\r"] dataUsingEncoding:NSUTF8StringEncoding]);
    NSString *(^text)(void) = ^{ return [[NSString alloc] initWithData:hands.got encoding:NSUTF8StringEncoding] ?: [[NSString alloc] initWithData:hands.got encoding:NSISOLatin1StringEncoding]; };
    until(wait, ^{ NSString *t = text(); return (BOOL)([t containsString:@"\r\nOK\r\n"] || [t containsString:@"ERROR"]); });
    return text();
}
static NSString *handsfree(void) {
    if (hands.open) return nil;
    if (!(hands = open_(HANDSFREE))) return @"the main phone refused calls";
    at(@"AT+BRSF=30", 2); at(@"AT+CIND=?", 2); at(@"AT+CIND?", 2); at(@"AT+CMER=3,0,0,1", 2); at(@"AT+CHLD=?", 2); at(@"AT+CLIP=1", 2); at(@"AT+CCWA=1", 2); at(@"AT+XAPL=05AC-0001-0100,7", 2);
    return nil;
}
static NSDictionary *callState(void) {   // 0 active, 1 held, 2 dialing, 3 ringing there, 4 ringing here, 5 waiting
    NSString *r = at(@"AT+CLCC", 2); NSArray *names = @[@"in a call", @"on hold", @"dialing", @"ringing", @"incoming", @"waiting"];
    NSRegularExpression *x = [NSRegularExpression regularExpressionWithPattern:@"\\+CLCC: *\\d+,\\d+,(\\d+),\\d+,\\d+(?:,\"([^\"]*)\",\\d+(?:,\"([^\"]*)\")?)?" options:0 error:nil];
    // The main phone sends the contact's name when it knows it, otherwise the number again. Invisible direction marks come with it.
    NSMutableCharacterSet *junk = [NSCharacterSet.controlCharacterSet mutableCopy]; [junk formUnionWithCharacterSet:NSCharacterSet.whitespaceCharacterSet]; [junk addCharactersInRange:NSMakeRange(0x2000, 0x70)]; [junk addCharactersInRange:NSMakeRange(0xa0, 1)];
    NSMutableArray<NSMutableDictionary *> *all = [NSMutableArray array]; NSArray *order = @[@2, @3, @1, @1, @0, @0];   // with two calls, one that rings comes first, then dialing, talking, held
    for (NSTextCheckingResult *m in [x matchesInString:r options:0 range:NSMakeRange(0, r.length)]) {
        NSString *(^part)(int) = ^NSString *(int i) { return [m rangeAtIndex:i].location == NSNotFound ? @"" : [r substringWithRange:[m rangeAtIndex:i]]; };
        int code = MIN(5, part(1).intValue); [all addObject:[@{@"state": names[code], @"number": part(2), @"name": [part(3) stringByTrimmingCharactersInSet:junk], @"order": order[code]} mutableCopy]];
    }
    if (!all.count) return @{@"state": @"no call"};
    [all sortUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"order" ascending:YES]]];
    NSMutableDictionary *first = all[0]; [first removeObjectForKey:@"order"];
    if (all.count > 1) { first[@"other"] = [all[1][@"name"] length] ? all[1][@"name"] : all[1][@"number"]; first[@"other_state"] = all[1][@"state"]; }
    return first;
}
static NSDictionary *calls(NSString *what, NSString *number) {
    NSString *problem = handsfree(); if (problem) return @{@"problem": problem};
    NSString *r = @"OK";
    if ([what isEqual:@"call"]) { if (![callState()[@"state"] isEqual:@"no call"]) return @{@"problem": @"there's already a call"}; r = at([NSString stringWithFormat:@"ATD%@;", number], 5); }
    // With two calls, CHLD decides: 0 turns the waiting one away, 1 ends this one and takes the other, 2 puts this one on hold and takes the other.
    if (![what isEqual:@"status"] && ![what isEqual:@"call"]) {
        NSDictionary *now = callState(); BOOL second = [now[@"state"] isEqual:@"waiting"], two = now[@"other"] != nil;
        if ([what isEqual:@"answer"]) r = at(second ? @"AT+CHLD=2" : @"ATA", 4);
        if ([what isEqual:@"swap"]) r = at(@"AT+CHLD=2", 4);
        if ([what isEqual:@"hangup"]) r = at(second || [now[@"state"] isEqual:@"on hold"] ? @"AT+CHLD=0" : two ? @"AT+CHLD=1" : @"AT+CHUP", 4);
    }
    if ([r containsString:@"ERROR"] || ![r containsString:@"OK"]) return @{@"problem": [what isEqual:@"hangup"] ? @"there's no call to end" : [what isEqual:@"answer"] ? @"nobody is calling" : @"the main phone refused"};
    if (![what isEqual:@"status"]) until(0.6, ^{ return NO; });
    return callState();
}

// MARK: texts (Message Access Profile) and contacts (Phone Book Access Profile), which speak the same language
static uint32_t msgsID, bookID;
#define connection (*(with == book ? &bookID : &msgsID))
static NSMutableData *packet(uint8_t op) { uint8_t b[] = {op, 0, 0}; return [NSMutableData dataWithBytes:b length:3]; }
static void head(NSMutableData *d, uint8_t id, NSData *v) { uint16_t n = CFSwapInt16HostToBig(v.length + 3); [d appendBytes:&id length:1]; [d appendBytes:&n length:2]; [d appendData:v]; }
static void number(NSMutableData *d, uint8_t id, uint32_t v) { v = CFSwapInt32HostToBig(v); [d appendBytes:&id length:1]; [d appendBytes:&v length:4]; }
static NSData *name(NSString *s) { NSMutableData *d = [[s dataUsingEncoding:NSUTF16BigEndianStringEncoding] mutableCopy]; if (s.length) [d appendBytes:"\0\0" length:2]; return d; }
static int talk(NSMutableData *d, NSData **reply) {   // sends one packet and waits for the whole answer
    uint16_t n = CFSwapInt16HostToBig(d.length); [d replaceBytesInRange:NSMakeRange(1, 2) withBytes:&n]; NSMutableData *got = with.got; got.length = 0; put(with, d);
    NSUInteger (^size)(void) = ^NSUInteger { const uint8_t *b = got.bytes; return got.length < 3 ? NSUIntegerMax : b[1] << 8 | b[2]; };
    if (!until(12, ^{ return (BOOL)(got.length >= 3 && got.length >= size()); })) return 0;
    if (reply) *reply = [got subdataWithRange:NSMakeRange(0, size())];
    return ((const uint8_t *)got.bytes)[0];
}
static void body(NSData *r, NSMutableData *into) {
    const uint8_t *b = r.bytes; for (NSUInteger i = 3; i < r.length;) {
        uint8_t h = b[i]; if ((h & 0xc0) == 0xc0) { i += 5; continue; } if ((h & 0xc0) == 0x80) { i += 2; continue; }
        if (i + 3 > r.length) break; NSUInteger n = b[i + 1] << 8 | b[i + 2]; if (n < 3 || i + n > r.length) break;
        if (h == 0x48 || h == 0x49) [into appendBytes:b + i + 3 length:n - 3];
        i += n;
    }
}
static BOOL hello(const uint8_t *who, int *code) {
    NSMutableData *d = packet(0x80); [d appendBytes:"\x10\x00\x0f\xa0" length:4]; head(d, 0x46, [NSData dataWithBytes:who length:16]);
    NSData *r; if ((*code = talk(d, &r)) != 0xa0) return NO;
    const uint8_t *b = r.bytes; for (NSUInteger i = 7; i + 5 <= r.length; i++) if (b[i] == 0xcb) { connection = b[i + 1] << 24 | b[i + 2] << 16 | b[i + 3] << 8 | b[i + 4]; break; }
    return YES;
}
static NSString *login(void) {
    const uint8_t who[] = {0xbb, 0x58, 0x2b, 0x40, 0x42, 0x0c, 0x11, 0xdb, 0xb0, 0xde, 0x08, 0x00, 0x20, 0x0c, 0x9a, 0x66};
    int code = 0; hello(who, &code); NSMutableData *d;
    if (code == 0xc3) return @"the main phone hasn't allowed messages: turn on Show Message Notifications for this phone in its Bluetooth settings";
    if (code != 0xa0) return @"the main phone refused messages";
    for (NSString *folder in @[@"telecom", @"msg"]) { d = packet(0x85); [d appendBytes:"\x02\x00" length:2]; number(d, 0xcb, connection); head(d, 0x01, name(folder)); if (talk(d, nil) != 0xa0) return @"the message folders didn't open"; }
    return nil;
}
static void logout(void) { NSMutableData *d = packet(0x81); number(d, 0xcb, connection); talk(d, nil); }
static NSData *fetch(NSString *type, NSString *what, NSData *options, int *code) {
    NSMutableData *d = packet(0x83), *all = [NSMutableData data]; number(d, 0xcb, connection);
    NSMutableData *t = [[type dataUsingEncoding:NSASCIIStringEncoding] mutableCopy]; [t appendBytes:"\0" length:1];
    head(d, 0x42, t); head(d, 0x01, name(what)); head(d, 0x4c, options);
    for (int i = 0; i < 200; i++) { NSData *r; *code = talk(d, &r); if (r) body(r, all); if (*code != 0x90) break; d = packet(0x83); number(d, 0xcb, connection); }
    return all;
}
@interface Listing : NSObject <NSXMLParserDelegate> @property NSMutableArray *found; @end
@implementation Listing
- (void)parser:(NSXMLParser *)p didStartElement:(NSString *)e namespaceURI:(NSString *)u qualifiedName:(NSString *)q attributes:(NSDictionary *)a {
    if (![e isEqual:@"msg"]) return;
    NSMutableDictionary *m = [NSMutableDictionary dictionary];
    for (NSArray *k in @[@[@"handle", @"handle"], @[@"subject", @"text"], @[@"datetime", @"at"], @[@"sender_name", @"from"], @[@"sender_addressing", @"from_number"],
                         @[@"recipient_name", @"to"], @[@"recipient_addressing", @"to_number"], @[@"read", @"read"], @[@"type", @"type"]]) if ([a[k[0]] length]) m[k[1]] = a[k[0]];
    [self.found addObject:m];
}
@end
static NSDictionary *messages(NSString *folder, int count) {
    uint8_t o[] = {0x01, 2, count >> 8, count & 0xff, 0x13, 1, 255};   // how many, and how much of each text to show
    int code; NSData *xml = fetch(@"x-bt/MAP-msg-listing", folder, [NSData dataWithBytes:o length:7], &code);
    if (code != 0xa0) return @{@"problem": [NSString stringWithFormat:@"couldn't list messages (%#x)", code]};
    Listing *l = [Listing new]; l.found = [NSMutableArray array]; NSXMLParser *p = [[NSXMLParser alloc] initWithData:xml]; p.delegate = l; [p parse];
    return @{@"messages": l.found};
}
static NSDictionary *read_(NSString *handle) {
    int code; NSData *d = fetch(@"x-bt/message", handle, [NSData dataWithBytes:"\x0a\x01\x00\x14\x01\x01" length:6], &code);
    NSString *s = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
    NSRange a = [s rangeOfString:@"BEGIN:MSG\r\n"], b = [s rangeOfString:@"\r\nEND:MSG" options:NSBackwardsSearch];
    if (code != 0xa0 || !s || a.location == NSNotFound || b.location == NSNotFound || b.location < NSMaxRange(a)) return @{@"problem": [NSString stringWithFormat:@"couldn't read it (%#x)", code]};
    return @{@"text": [s substringWithRange:NSMakeRange(NSMaxRange(a), b.location - NSMaxRange(a))]};
}
static NSDictionary *text(NSString *to, NSString *say) {
    say = [say stringByReplacingOccurrencesOfString:@"END:MSG" withString:@"END MSG"];
    NSString *m = [NSString stringWithFormat:@"BEGIN:MSG\r\n%@\r\nEND:MSG\r\n", say];
    NSString *all = [NSString stringWithFormat:@"BEGIN:BMSG\r\nVERSION:1.0\r\nSTATUS:READ\r\nTYPE:SMS_GSM\r\nFOLDER:telecom/msg/outbox\r\nBEGIN:BENV\r\nBEGIN:VCARD\r\nVERSION:2.1\r\nN:\r\nTEL:%@\r\nEND:VCARD\r\n"
        "BEGIN:BBODY\r\nCHARSET:UTF-8\r\nLENGTH:%lu\r\n%@END:BBODY\r\nEND:BENV\r\nEND:BMSG\r\n", to, (unsigned long)[m lengthOfBytesUsingEncoding:NSUTF8StringEncoding], m];
    NSMutableData *d = packet(0x82); number(d, 0xcb, connection); head(d, 0x42, [NSData dataWithBytes:"x-bt/message" length:13]); head(d, 0x01, name(@"outbox"));
    head(d, 0x4c, [NSData dataWithBytes:"\x0b\x01\x00\x0c\x01\x01\x14\x01\x01" length:9]);   // keep a copy, retry, UTF-8
    head(d, 0x49, [all dataUsingEncoding:NSUTF8StringEncoding]);
    if (d.length > 3900) return @{@"problem": @"that message is too long"};
    int code = talk(d, nil);   // "handed over" is all Bluetooth tells us; delivery is the main phone's business
    return code == 0xa0 ? @{@"sent": @YES} : @{@"problem": [NSString stringWithFormat:@"the main phone didn't take the message (%#x)", code]};
}

static NSDictionary *contacts(void) {
    if (!book.open) {
        if (!(book = open_(PHONEBOOK))) return @{@"problem": @"the main phone refused contacts"};
        with = book; int code = 0;
        const uint8_t who[] = {0x79, 0x61, 0x35, 0xf0, 0xf0, 0xc5, 0x11, 0xd8, 0x09, 0x66, 0x08, 0x00, 0x20, 0x0c, 0x9a, 0x66};
        if (!hello(who, &code)) { shut(book); return @{@"problem": [NSString stringWithFormat:@"the main phone hasn't allowed contacts: turn on Sync Contacts for this phone in its Bluetooth settings (%#x)", code]}; }
    }
    with = book; int code;
    const uint8_t o[] = {0x04, 2, 0xff, 0xff, 0x06, 8, 0, 0, 0, 0, 0, 0, 0, 0x86, 0x07, 1, 1};   // everyone, but only names and numbers, as vCard 3.0
    NSData *all = fetch(@"x-bt/phonebook", @"telecom/pb.vcf", [NSData dataWithBytes:o length:sizeof o], &code);
    if (code != 0xa0) return @{@"problem": [NSString stringWithFormat:@"couldn't read the contacts (%#x)", code]};
    if (!all.length) return @{@"problem": @"the main phone shares no contacts: turn on Sync Contacts for this phone in its Bluetooth settings"};
    return @{@"cards": [[NSString alloc] initWithData:all encoding:NSUTF8StringEncoding] ?: @""};
}

static NSDictionary *run(NSString *what, NSArray<NSString *> *args, NSString *say) {
    NSString *arg = args.firstObject ?: @"";
    BOOL call = [@[@"status", @"call", @"answer", @"hangup", @"swap"] containsObject:what], msg = [@[@"messages", @"read", @"text"] containsObject:what];
    if (getenv("PROBE") && [what isEqual:@"at"]) {   // for development: raw commands, with everything the main phone says
        NSString *p = handsfree(); if (p) return @{@"problem": p}; NSMutableArray *log = [NSMutableArray array];
        for (NSString *a in args) {
            if ([a hasPrefix:@"wait"]) { hands.got.length = 0; until([a substringFromIndex:4].doubleValue, ^{ return NO; }); [log addObject:@[a, [[NSString alloc] initWithData:hands.got encoding:NSISOLatin1StringEncoding]]]; }
            else [log addObject:@[a, at(a, 3)]];
        }
        return @{@"log": log};
    }
    if ([what isEqual:@"siri"]) {   // the main phone starts listening with its own microphone
        NSString *p = handsfree(); if (p) return @{@"problem": p};
        return [at(@"AT+BVRA=1", 4) containsString:@"OK"] ? @{@"listening": @YES} : @{@"problem": @"the main phone didn't start Siri"};
    }
    if ([what isEqual:@"contacts"]) return contacts();
    if (!call && !msg) return @{@"problem": @"btphone serve | status | call | answer | hangup | messages | read | text | contacts"};
    if ([what isEqual:@"call"] || [what isEqual:@"text"]) {
        arg = [[arg componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" ()-."]] componentsJoinedByString:@""];
        if ([arg rangeOfString:@"^\\+?[0-9]{3,15}$" options:NSRegularExpressionSearch].location == NSNotFound) return @{@"problem": @"that isn't a phone number"};
    }
    if ([what isEqual:@"read"] && [arg rangeOfString:@"^[0-9A-Fa-f]{1,32}$" options:NSRegularExpressionSearch].location == NSNotFound) return @{@"problem": @"that isn't a message handle"};
    say = [say stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if ([what isEqual:@"text"] && !say.length) return @{@"problem": @"the message is empty"};
    if (call) return calls(what, arg);
    // The main phone refuses this channel a second time on the same link, so once open it stays open.
    if (!msgs.open) {
        if (!(msgs = open_(MESSAGES))) return @{@"problem": @"the main phone refused messages"};
        with = msgs;
        NSString *problem = login(); if (problem) { shut(msgs); return @{@"problem": problem}; }
    }
    with = msgs;
    if ([what isEqual:@"messages"]) return messages([arg isEqual:@"sent"] ? @"sent" : @"inbox", args.count > 1 ? MAX(1, MIN(50, args[1].intValue)) : 10);
    return [what isEqual:@"read"] ? read_(arg) : text(arg, say);
}
/// Stays connected: takes {"id", "do", "args", "text"} per line, answers with the same id, and reports calls as they happen.
static volatile sig_atomic_t leaving;
static void leave(int s) { leaving = 1; }
static int serve(void) {
    NSString *problem = link_() ?: handsfree(); if (problem) return finish(@{@"event": @"link", @"problem": problem}), 1;
    finish(@{@"event": @"link", @"connected": @YES});
    NSMutableData *in = [NSMutableData data]; __block NSDictionary *last = nil; __block double again = 0;
    void (^report)(void) = ^{
        changed = NO; NSDictionary *now = callState(); BOOL idle = [now[@"state"] isEqual:@"no call"];
        if (![now isEqual:last]) { NSMutableDictionary *d = [now mutableCopy]; d[@"event"] = @"call"; finish(d); }
        last = now; again = idle ? 0 : CFAbsoluteTimeGetCurrent() + 1.5;   // follow a call closely until it is over
    };
    report();
    while (hands.open && !leaving) { @autoreleasepool {   // always ends by hanging up: the main phone refuses a new line while it thinks the old one is open
        if (!pump(0.2)) break;
        spin(0.005);
        NSString *heard = [[NSString alloc] initWithData:hands.got encoding:NSISOLatin1StringEncoding];
        if (changed || [heard rangeOfString:@"RING|\\+CCWA|\\+CIEV: *[2-7]," options:NSRegularExpressionSearch].length || (again && CFAbsoluteTimeGetCurrent() > again)) report();
        else hands.got.length = 0;
        fd_set r; FD_ZERO(&r); FD_SET(0, &r); struct timeval none = {0, 0};
        if (select(1, &r, 0, 0, &none) <= 0) continue;
        uint8_t b[4096]; ssize_t n = read(0, b, sizeof b); if (n <= 0) break;   // whoever started this is gone
        [in appendBytes:b length:n];
        for (NSRange e; (e = [in rangeOfData:[NSData dataWithBytes:"\n" length:1] options:0 range:NSMakeRange(0, in.length)]).location != NSNotFound;) {
            NSDictionary *q = [NSJSONSerialization JSONObjectWithData:[in subdataWithRange:NSMakeRange(0, e.location)] options:0 error:nil];
            [in replaceBytesInRange:NSMakeRange(0, NSMaxRange(e)) withBytes:0 length:0]; if (![q isKindOfClass:NSDictionary.class]) continue;
            NSMutableArray *args = [NSMutableArray array]; if ([q[@"args"] isKindOfClass:NSArray.class]) for (id a in q[@"args"]) [args addObject:[a description]];
            NSMutableDictionary *out = [run([q[@"do"] description], args, [q[@"text"] isKindOfClass:NSString.class] ? q[@"text"] : @"") mutableCopy]; out[@"id"] = q[@"id"] ?: @0; finish(out); changed = YES;
        }
    } }
    finish(@{@"event": @"link", @"connected": @NO}); close_(); return 0;
}

int main(int n, char **v) { @autoreleasepool {
    setvbuf(stdout, NULL, _IOLBF, 0); signal(SIGPIPE, SIG_IGN);
    NSString *what = n > 1 ? @(v[1]) : @"", *say = nil; NSMutableArray *args = [NSMutableArray array]; for (int i = 2; i < n; i++) [args addObject:@(v[i])];
    int lock = open("/var/jb/var/mobile/.btphone.lock", O_CREAT | O_RDWR, 0600);   // the main phone accepts one link at a time
    if (flock(lock, LOCK_EX | LOCK_NB)) return finish(@{@"problem": @"another btphone is connected"}), 1;
    if ([what isEqual:@"serve"]) { signal(SIGTERM, leave); return serve(); }
    if ([what isEqual:@"text"]) say = [[NSString alloc] initWithData:[NSFileHandle.fileHandleWithStandardInput readDataToEndOfFile] encoding:NSUTF8StringEncoding];
    alarm(50); NSString *problem = link_(); NSDictionary *out = problem ? @{@"problem": problem} : run(what, args, say);
    close_(); finish(out);
    return out[@"problem"] ? 1 : 0;
} }
