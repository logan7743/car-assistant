// Opens an app even from the lock screen, on a phone without a passcode.
// openapp <bundle id> [link]               open it once, optionally at a link such as https://www.youtube.com/watch?v=...
// openapp behind <bundle id> [link]            start it in the background; the screen does not change
// openapp keep <bundle id> [allowed ...]   dock mode: while charging, bring it back whenever the home screen or another app shows
// openapp front                            print what is on screen
// To use the phone normally, unplug it or create the file ~/dock-off. Delete the file to lock it again.
#import <Foundation/Foundation.h>
#import <dlfcn.h>
#import <spawn.h>
#import <sys/wait.h>
@interface NSObject (FBS)
+ (id)sharedService; - (void)openApplication:(NSString *)i options:(NSDictionary *)o withResult:(void (^)(NSError *))r;
@end
static BOOL charging(void) {
    static CFTypeRef (*info)(void); static CFStringRef (*source)(CFTypeRef);
    if (!info) {
        void *io = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW);
        info = dlsym(io, "IOPSCopyPowerSourcesInfo"); source = dlsym(io, "IOPSGetProvidingPowerSourceType");
    }
    CFTypeRef i = info && source ? info() : NULL; if (!i) return YES;
    CFStringRef s = source(i); BOOL yes = s && CFEqual(s, CFSTR("AC Power"));
    CFRelease(i); return yes;
}
static BOOL quiet;   // start the app behind whatever is on screen
static NSString *goTo;   // a link to hand to the app as it opens: no "Open in ...?" question on screen
static int openIt(NSString *app) {
    dlopen("/System/Library/PrivateFrameworks/FrontBoardServices.framework/FrontBoardServices", RTLD_NOW);
    static void *sbs; if (!sbs) sbs = dlopen("/System/Library/PrivateFrameworks/SpringBoardServices.framework/SpringBoardServices", RTLD_NOW);
    void (*undim)(void) = dlsym(sbs, "SBSUndimScreen"); if (undim) undim();
    __block int result = 3; dispatch_semaphore_t done = dispatch_semaphore_create(0);
    [[NSClassFromString(@"FBSSystemService") sharedService] openApplication:app
        options:quiet && goTo ? @{@"__ActivateSuspended": @YES, @"__UnlockDevice": @YES, @"__PayloadURL": [NSURL URLWithString:goTo]} : quiet ? @{@"__ActivateSuspended": @YES, @"__UnlockDevice": @YES} : goTo ? @{@"__UnlockDevice": @YES, @"__PromptUnlockDevice": @YES, @"__PayloadURL": [NSURL URLWithString:goTo]} : @{@"__UnlockDevice": @YES, @"__PromptUnlockDevice": @YES} withResult:^(NSError *e) {
        if (e) printf("not opened: %s\n", e.description.UTF8String);
        result = e ? 1 : 0; dispatch_semaphore_signal(done);
    }];
    dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 8 * NSEC_PER_SEC));
    if (result == 3) printf("no reply\n");
    return result;
}
// iOS can forget a jailbreak app after a restart. This registers it again.
static void reg(const char *folder) {
    pid_t p; int st; extern char **environ;
    char *args[] = {"uicache", "-p", (char *)folder, NULL};
    if (!posix_spawn(&p, "/var/jb/usr/bin/uicache", NULL, NULL, args, environ)) { waitpid(p, &st, 0); printf("registered %s again, result %d\n", folder, WEXITSTATUS(st)); }
}
static NSString *front(void) {
    static CFStringRef (*copy)(void);
    if (!copy) copy = dlsym(dlopen("/System/Library/PrivateFrameworks/SpringBoardServices.framework/SpringBoardServices", RTLD_NOW), "SBSCopyFrontmostApplicationDisplayIdentifier");
    return copy ? CFBridgingRelease(copy()) : nil;
}
int main(int n, char **v) { @autoreleasepool {
    setvbuf(stdout, NULL, _IOLBF, 0);
    if (n < 2) return fprintf(stderr, "openapp <bundle id> | keep <bundle id> [allowed ...] | front\n"), 2;
    if (!strcmp(v[1], "front")) return printf("%s\n", front().UTF8String ?: "(home or lock screen)"), 0;
    if (!strcmp(v[1], "behind") && n >= 3) { quiet = YES; if (n > 3) goTo = @(v[3]); return openIt(@(v[2])); }
    if (strcmp(v[1], "keep") && n == 3) { goTo = @(v[2]); return openIt(@(v[1])); }
    if (strcmp(v[1], "keep") || n < 3) return openIt(@(v[1]));
    NSMutableSet *allowed = [NSMutableSet set]; for (int i = 2; i < n; i++) [allowed addObject:@(v[i])];
    for (int misses = 0;; ) { @autoreleasepool {
        NSString *now = front();
        if ((now && [allowed containsObject:now]) || !charging() || !access("/var/jb/var/mobile/dock-off", F_OK)) misses = 0;
        else if (++misses > 1) {   // twice in a row, so switching between two allowed apps is left alone
            time_t t = time(NULL); char b[32]; strftime(b, sizeof b, "%m-%d %H:%M:%S", localtime(&t));
            printf("%s %s was showing, opening %s\n", b, now.UTF8String ?: "home or lock screen", v[2]);
            if (openIt(@(v[2]))) { reg(getenv("APP_FOLDER") ?: "/var/jb/Applications/Car.app"); sleep(2); }
            misses = 0;
        }
        usleep(600000);
    } }
} }
