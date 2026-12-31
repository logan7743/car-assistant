// Presses the screen without a finger. Needs root. Positions run from 0 to 1 across the upright screen (0 0 is top left).
// tap <x> <y>                 one press
// tap <x> <y> <x2> <y2> [ms]  a drag from the first point to the second, 300 ms unless given
#import <Foundation/Foundation.h>
#import <mach/mach_time.h>
typedef struct __IOHIDEvent *IOHIDEventRef;
typedef struct __IOHIDEventSystemClient *IOHIDEventSystemClientRef;
IOHIDEventSystemClientRef IOHIDEventSystemClientCreate(CFAllocatorRef);
void IOHIDEventSystemClientDispatchEvent(IOHIDEventSystemClientRef, IOHIDEventRef);
IOHIDEventRef IOHIDEventCreateDigitizerEvent(CFAllocatorRef, uint64_t, uint32_t, uint32_t, uint32_t, uint32_t, uint32_t, double, double, double, double, double, Boolean, Boolean, uint32_t);
IOHIDEventRef IOHIDEventCreateDigitizerFingerEvent(CFAllocatorRef, uint64_t, uint32_t, uint32_t, uint32_t, double, double, double, double, double, Boolean, Boolean, uint32_t);
void IOHIDEventAppendEvent(IOHIDEventRef, IOHIDEventRef, uint32_t);
void IOHIDEventSetIntegerValue(IOHIDEventRef, uint32_t, long);
void IOHIDEventSetSenderID(IOHIDEventRef, uint64_t);
static void send(IOHIDEventSystemClientRef c, double x, double y, Boolean down, uint32_t what) {
    uint64_t now = mach_absolute_time();
    IOHIDEventRef hand = IOHIDEventCreateDigitizerEvent(kCFAllocatorDefault, now, 3, 0, 0, what == 4 ? 4 : 2, 0, 0, 0, 0, 0, 0, 0, down, 0);
    IOHIDEventSetIntegerValue(hand, 0xB0019, 1);   // the display's own touch surface
    IOHIDEventRef finger = IOHIDEventCreateDigitizerFingerEvent(kCFAllocatorDefault, now, 1, 2, what, x, y, 0, 0, 0, down, down, 0);
    IOHIDEventAppendEvent(hand, finger, 0);
    IOHIDEventSetSenderID(hand, 0x8000000817319372);
    IOHIDEventSystemClientDispatchEvent(c, hand);
    CFRelease(finger); CFRelease(hand);
}
int main(int n, char **v) {
    if (n != 3 && n != 5 && n != 6) return fprintf(stderr, "tap <x> <y> [<x2> <y2> [ms]]\n"), 2;
    IOHIDEventSystemClientRef c = IOHIDEventSystemClientCreate(kCFAllocatorDefault);
    if (!c) return fprintf(stderr, "no access to touch events\n"), 1;
    double x = atof(v[1]), y = atof(v[2]);
    send(c, x, y, 1, 3); usleep(70000);
    if (n > 3) {
        double x2 = atof(v[3]), y2 = atof(v[4]); int steps = (n > 5 ? atoi(v[5]) : 300) / 15;
        for (int i = 1; i <= steps; i++) { send(c, x + (x2 - x) * i / steps, y + (y2 - y) * i / steps, 1, 4); usleep(15000); }
        x = x2; y = y2;
    }
    send(c, x, y, 0, 3); usleep(50000);
    return 0;
}
