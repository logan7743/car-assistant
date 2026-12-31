// What is playing on this phone, in any app, and its transport controls. No screen touches needed.
// media now [cover.jpg]   one JSON line: app, title, artist, album, playing, elapsed, duration; saves the cover if a path is given
// media play | pause | toggle | next | previous
#import <Foundation/Foundation.h>
#import <dlfcn.h>
static void *lib;
static void *sym(const char *n) { return dlsym(lib, n); }
int main(int n, char **v) { @autoreleasepool {
    lib = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
    if (n < 2 || !lib) return fprintf(stderr, "media now [cover.jpg] | play | pause | toggle | next | previous\n"), 2;
    NSDictionary *keys = @{@"play": @0, @"pause": @1, @"toggle": @2, @"next": @4, @"previous": @5};
    NSNumber *key = keys[@(v[1])];
    if (key) {
        BOOL (*send)(int, id) = sym("MRMediaRemoteSendCommand");
        BOOL sent = send && send(key.intValue, nil);
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.4]];   // leaving at once can drop the command before it is delivered
        return sent ? 0 : 1;
    }
    if (!strcmp(v[1], "wake") && n > 2) {   // media wake <bundle id>: the play key, aimed at one app, which lets it start sound from the background
        BOOL (*to)(int, id, id, id, unsigned, dispatch_queue_t, void (^)(unsigned, id)) = sym("MRMediaRemoteSendCommandToApp");
        if (!to) return fprintf(stderr, "not available\n"), 1;
        dispatch_semaphore_t done = dispatch_semaphore_create(0);
        to(0, nil, nil, @(v[2]), 0, dispatch_get_global_queue(0, 0), ^(unsigned e, id r) { printf("result %u\n", e); dispatch_semaphore_signal(done); });
        dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC));
        return 0;
    }
    if (strcmp(v[1], "now")) return 2;
    void (*info)(dispatch_queue_t, void (^)(NSDictionary *)) = sym("MRMediaRemoteGetNowPlayingInfo");
    void (*isPlaying)(dispatch_queue_t, void (^)(BOOL)) = sym("MRMediaRemoteGetNowPlayingApplicationIsPlaying");
    void (*client)(dispatch_queue_t, void (^)(id)) = sym("MRMediaRemoteGetNowPlayingClient");
    NSString *(*bundle)(id) = sym("MRNowPlayingClientGetBundleIdentifier");
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    dispatch_queue_t q = dispatch_queue_create("media", NULL); dispatch_group_t g = dispatch_group_create();
    NSString *coverPath = n > 2 ? @(v[2]) : nil;
    dispatch_group_enter(g); info(q, ^(NSDictionary *i) {
        for (NSString *k in @[@"Title", @"Artist", @"Album", @"ElapsedTime", @"Duration"]) {
            id value = i[[@"kMRMediaRemoteNowPlayingInfo" stringByAppendingString:k]];
            if (value) out[k.lowercaseString] = value;
        }
        NSData *art = i[@"kMRMediaRemoteNowPlayingInfoArtworkData"];
        out[@"cover_bytes"] = @(art.length);
        if (art && coverPath) [art writeToFile:coverPath atomically:YES];
        dispatch_group_leave(g); });
    dispatch_group_enter(g); isPlaying(q, ^(BOOL on) { out[@"playing"] = @(on); dispatch_group_leave(g); });
    if (client && bundle) { dispatch_group_enter(g); client(q, ^(id c) { NSString *b = c ? bundle(c) : nil; if (b) out[@"app"] = b; dispatch_group_leave(g); }); }
    dispatch_group_wait(g, dispatch_time(DISPATCH_TIME_NOW, 4 * NSEC_PER_SEC));
    printf("%s\n", [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:out options:0 error:nil] encoding:NSUTF8StringEncoding].UTF8String);
} return 0; }
