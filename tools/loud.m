// loud <sound file> : plays it on the phone's speaker at a clear volume, then puts the volume back.
// The brain uses this to speak to Siri on the main phone, which has to hear it.
#import <AVFoundation/AVFoundation.h>
#import <dlfcn.h>
@interface NSObject (Volume) + (id)sharedAVSystemController; - (BOOL)setVolumeTo:(float)v forCategory:(id)c; - (BOOL)getVolume:(float *)v forCategory:(id)c; @end
int main(int n, char **v) { @autoreleasepool {
    if (n < 2) return 2;
    AVAudioSession *s = AVAudioSession.sharedInstance; [s setCategory:AVAudioSessionCategoryPlayback withOptions:AVAudioSessionCategoryOptionMixWithOthers error:nil]; [s setActive:YES error:nil];
    dlopen("/System/Library/PrivateFrameworks/Celestial.framework/Celestial", RTLD_NOW); id volume = [NSClassFromString(@"AVSystemController") sharedAVSystemController];
    float before = -1; [volume getVolume:&before forCategory:@"Audio/Video"]; if (before >= 0 && before < 0.75) [volume setVolumeTo:0.75 forCategory:@"Audio/Video"];
    AVAudioPlayer *p = [[AVAudioPlayer alloc] initWithContentsOfURL:[NSURL fileURLWithPath:@(v[1])] error:nil]; BOOL ok = [p play];
    for (int i = 0; i < 200 && p.playing; i++) [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
    if (before >= 0 && before < 0.75) [volume setVolumeTo:before forCategory:@"Audio/Video"];
    return ok ? 0 : 1;
} }
