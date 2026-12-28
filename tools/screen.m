// screen <folder> <count> <seconds between>: pictures of the phone's real screen, map and running animations included.
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <ImageIO/ImageIO.h>
#import <IOSurface/IOSurfaceRef.h>
#import <mach/mach.h>
#import <dlfcn.h>
#import <unistd.h>
int main(int c, char **v) { @autoreleasepool {
    if (c < 4) { fprintf(stderr, "screen <folder> <count> <seconds>\n"); return 1; }
    void *q = dlopen("/System/Library/Frameworks/QuartzCore.framework/QuartzCore", RTLD_NOW);
    void (*draw)(mach_port_t, CFStringRef, IOSurfaceRef, int, int) = dlsym(q, "CARenderServerRenderDisplay");
    if (!draw) { fprintf(stderr, "no CARenderServerRenderDisplay\n"); return 1; }
    int w = 1125, h = 2436, n = atoi(v[2]);   // iPhone X
    IOSurfaceRef s = IOSurfaceCreate((__bridge CFDictionaryRef)@{(id)kIOSurfaceWidth: @(w), (id)kIOSurfaceHeight: @(h), (id)kIOSurfaceBytesPerElement: @4, (id)kIOSurfaceBytesPerRow: @4608, (id)kIOSurfaceAllocSize: @(4608 * h), (id)kIOSurfacePixelFormat: @((uint32_t)'BGRA')});
    if (!s) { fprintf(stderr, "no surface\n"); return 1; }
    CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB(); double start = CFAbsoluteTimeGetCurrent();
    for (int i = 0; i < n; i++) @autoreleasepool {
        draw(MACH_PORT_NULL, CFSTR("LCD"), s, 0, 0);
        IOSurfaceLock(s, kIOSurfaceLockReadOnly, NULL);
        CGContextRef from = CGBitmapContextCreate(IOSurfaceGetBaseAddress(s), w, h, 8, IOSurfaceGetBytesPerRow(s), rgb, kCGImageAlphaNoneSkipFirst | kCGBitmapByteOrder32Little);
        CGImageRef big = CGBitmapContextCreateImage(from);
        CGContextRef to = CGBitmapContextCreate(NULL, w / 3, h / 3, 8, 0, rgb, kCGImageAlphaNoneSkipFirst | kCGBitmapByteOrder32Little);
        CGContextDrawImage(to, CGRectMake(0, 0, w / 3, h / 3), big); CGImageRef small = CGBitmapContextCreateImage(to);
        IOSurfaceUnlock(s, kIOSurfaceLockReadOnly, NULL);
        NSString *name = [NSString stringWithFormat:@"%s/screen-%d.jpg", v[1], i];
        CGImageDestinationRef out = CGImageDestinationCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:name], CFSTR("public.jpeg"), 1, NULL);
        CGImageDestinationAddImage(out, small, NULL); CGImageDestinationFinalize(out);
        CFRelease(out); CGImageRelease(small); CGImageRelease(big); CGContextRelease(to); CGContextRelease(from);
        double wait = start + (i + 1) * atof(v[3]) - CFAbsoluteTimeGetCurrent(); if (wait > 0) usleep(wait * 1e6);
    }
} return 0; }
