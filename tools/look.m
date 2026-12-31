// look [words]: reads the text on the phone's real screen, one line each: "x y text", where x and y (0 to 1) are the middle of it,
// ready for `tap x y`. `look turned` counts the words readable with the phone on its side, and prints only that number. With words, prints only the best match, or nothing and exit code 1. Text in upright apps only.
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <IOSurface/IOSurfaceRef.h>
#import <Vision/Vision.h>
#import <mach/mach.h>
#import <dlfcn.h>
#import <objc/runtime.h>
#import <CoreImage/CoreImage.h>
#import <Metal/Metal.h>
// Vision asks Core Image for an OpenGL context, which a command-line tool can't have, and crashes. Hand it a Metal one.
static id (*plainContext)(id, SEL, NSDictionary *);
static id metalContext(id me, SEL how, NSDictionary *options) {
    static id<MTLDevice> gpu; if (!gpu) gpu = MTLCreateSystemDefaultDevice();
    NSMutableDictionary *o = [NSMutableDictionary dictionaryWithDictionary:options ?: @{}]; [o removeObjectForKey:kCIContextUseSoftwareRenderer];
    if (getenv("DBG")) fprintf(stderr, "context asked with %s, gpu %p\n", options.description.UTF8String, gpu);
    return gpu ? [CIContext contextWithMTLDevice:gpu options:o] : plainContext(me, how, options);
}
// Reading mistakes are single letters ("Librarv"), so a word also matches with one letter in five wrong.
static BOOL near(NSString *text, NSString *word) {
    if ([text containsString:word]) return YES;
    NSInteger n = word.length, allowed = n / 5;
    if (!allowed || text.length < n) return NO;
    for (NSInteger at = 0; at + n <= (NSInteger)text.length; at++) {
        NSInteger wrong = 0;
        for (NSInteger i = 0; i < n && wrong <= allowed; i++) if ([text characterAtIndex:at + i] != [word characterAtIndex:i]) wrong++;
        if (wrong <= allowed) return YES;
    }
    return NO;
}
int main(int c, char **v) { @autoreleasepool {
    Method make = class_getClassMethod(CIContext.class, @selector(contextWithOptions:));
    plainContext = (void *)method_getImplementation(make); method_setImplementation(make, (IMP)metalContext);
    void *q = dlopen("/System/Library/Frameworks/QuartzCore.framework/QuartzCore", RTLD_NOW);
    void (*draw)(mach_port_t, CFStringRef, IOSurfaceRef, int, int) = dlsym(q, "CARenderServerRenderDisplay");
    if (!draw) { fprintf(stderr, "no CARenderServerRenderDisplay\n"); return 2; }
    int w = 1125, h = 2436;   // iPhone X
    IOSurfaceRef s = IOSurfaceCreate((__bridge CFDictionaryRef)@{(id)kIOSurfaceWidth: @(w), (id)kIOSurfaceHeight: @(h), (id)kIOSurfaceBytesPerElement: @4, (id)kIOSurfaceBytesPerRow: @4608, (id)kIOSurfaceAllocSize: @(4608 * h), (id)kIOSurfacePixelFormat: @((uint32_t)'BGRA')});
    if (!s) { fprintf(stderr, "no surface\n"); return 2; }
    draw(MACH_PORT_NULL, CFSTR("LCD"), s, 0, 0);
    CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
    IOSurfaceLock(s, kIOSurfaceLockReadOnly, NULL);
    CGContextRef from = CGBitmapContextCreate(IOSurfaceGetBaseAddress(s), w, h, 8, IOSurfaceGetBytesPerRow(s), rgb, kCGImageAlphaNoneSkipFirst | kCGBitmapByteOrder32Little);
    CGImageRef picture = CGBitmapContextCreateImage(from);
    IOSurfaceUnlock(s, kIOSurfaceLockReadOnly, NULL);
    if (getenv("DBG")) fprintf(stderr, "captured %p\n", picture);
    VNRecognizeTextRequest *read = [VNRecognizeTextRequest new];
    read.recognitionLevel = VNRequestTextRecognitionLevelAccurate; read.usesLanguageCorrection = NO;
    NSError *e = nil;
    if (c == 2 && !strcmp(v[1], "turned")) {   // the same picture read both ways round on its side: is the phone upright or sideways?
        unsigned long most = 0;
        for (NSNumber *way in @[@(kCGImagePropertyOrientationLeft), @(kCGImagePropertyOrientationRight)]) {
            VNRecognizeTextRequest *r = [VNRecognizeTextRequest new]; r.recognitionLevel = VNRequestTextRecognitionLevelFast;
            [[[VNImageRequestHandler alloc] initWithCGImage:picture orientation:way.unsignedIntValue options:@{}] performRequests:@[r] error:nil];
            unsigned long letters = 0; for (VNRecognizedTextObservation *o in r.results) letters += [o topCandidates:1].firstObject.string.length;
            if (letters > most) most = letters;
        }
        return printf("%lu\n", most), 0;
    }
    if (![[[VNImageRequestHandler alloc] initWithCGImage:picture options:@{}] performRequests:@[read] error:&e]) { fprintf(stderr, "%s\n", e.localizedDescription.UTF8String); return 2; }
    if (getenv("DBG")) fprintf(stderr, "read %lu\n", (unsigned long)read.results.count);
    NSMutableArray *want = [NSMutableArray array];
    for (int i = 1; i < c; i++) for (NSString *word in [@(v[i]).lowercaseString componentsSeparatedByString:@" "]) if (word.length) [want addObject:word];
    double best = 0; NSString *bestLine = nil;
    for (VNRecognizedTextObservation *o in read.results) {
        NSString *text = [o topCandidates:1].firstObject.string; if (!text.length) continue;
        CGRect b = o.boundingBox;
        NSString *line = [NSString stringWithFormat:@"%.3f %.3f %@", CGRectGetMidX(b), 1 - CGRectGetMidY(b), text];
        if (!want.count) { printf("%s\n", line.UTF8String); continue; }
        int hits = 0; for (NSString *word in want) if (near(text.lowercaseString, word)) hits++;
        double score = (double)hits / want.count - (hits ? text.length / 10000.0 : 0);   // all the words, in the shortest text
        if (score > best) { best = score; bestLine = line; }
    }
    if (want.count) { if (!bestLine || best < 0.5) return 1; printf("%s\n", bestLine.UTF8String); }
} return 0; }
