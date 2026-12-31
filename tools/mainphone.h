// The paired main phone. Headphones are in the same list, and connected ones come first, so take the one iOS calls a phone.
#import <Foundation/Foundation.h>
@interface NSObject (MainPhone)
- (id)retrievePairedPeersWithOptions:(id)o; - (unsigned)deviceType;
@end
static id mainPhone(id classic) {
    for (id p in [classic retrievePairedPeersWithOptions:@{}])
        if ([p respondsToSelector:@selector(deviceType)] && [p deviceType] == 12) return p;   // 12 is iOS's "MobilePhone"
    return nil;
}
