/* Loads the plugin the way Double Commander does, into a viewer window and into a panel
 * of a larger window, and presses keys. The application class stands in for the LCL one:
 * it sees keys in sendEvent:, where Double Commander runs its shortcuts. */
#import <AVFoundation/AVFoundation.h>
#import <AVKit/AVKit.h>
#import <Cocoa/Cocoa.h>
#include <dlfcn.h>

static int checks, failures;
#define CHECK(x) \
    do { \
        checks++; \
        if (!(x)) { \
            failures++; \
            printf("FAILED line %d: %s\n", __LINE__, #x); \
        } \
    } while (0)

static int seen; /* key events which reached "Double Commander" */
@interface App : NSApplication
@end
@implementation App
- (void)sendEvent:(NSEvent *)e
{
    if (e.type == NSEventTypeKeyDown || e.type == NSEventTypeKeyUp)
        seen++;
    else
        [super sendEvent:e];
}
@end

@interface List : NSView
@end
@implementation List
- (BOOL)acceptsFirstResponder { return YES; }
@end

static void pump(double seconds)
{
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:seconds];
    do {
        NSEvent *e = [NSApp nextEventMatchingMask:NSEventMaskAny untilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]
                                           inMode:NSDefaultRunLoopMode dequeue:YES];
        if (e)
            [NSApp sendEvent:e];
    } while (end.timeIntervalSinceNow > 0);
}
#define WAIT(x) for (int i_ = 0; i_ < 300 && !(x); i_++) pump(0.03)

static NSWindow *target;
/* Returns how many of the two events (press, release) Double Commander got. */
static int key(unsigned short code, NSString *chars, NSEventModifierFlags mods)
{
    int before = seen;
    for (int up = 0; up < 2; up++)
        [NSApp sendEvent:[NSEvent keyEventWithType:up ? NSEventTypeKeyUp : NSEventTypeKeyDown
                                          location:NSZeroPoint modifierFlags:mods timestamp:0
                                      windowNumber:target.windowNumber context:nil characters:chars
                       charactersIgnoringModifiers:chars isARepeat:NO keyCode:code]];
    return seen - before;
}
static NSEvent *mouse(NSEventType type, NSPoint p)
{
    return [NSEvent mouseEventWithType:type location:p modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime
                          windowNumber:target.windowNumber context:nil eventNumber:0 clickCount:1 pressure:1];
}
static void click(NSPoint p)
{
    [NSApp postEvent:mouse(NSEventTypeLeftMouseUp, p) atStart:NO]; /* controls wait for it */
    [NSApp sendEvent:mouse(NSEventTypeLeftMouseDown, p)];
    pump(0.2);
}

static void make_movie(NSString *path) /* 60 s, 10 frames per second */
{
    AVAssetWriter *w = [AVAssetWriter assetWriterWithURL:[NSURL fileURLWithPath:path] fileType:AVFileTypeMPEG4 error:nil];
    AVAssetWriterInput *in = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:@{
        AVVideoCodecKey : AVVideoCodecTypeH264, AVVideoWidthKey : @320, AVVideoHeightKey : @240}];
    AVAssetWriterInputPixelBufferAdaptor *a = [AVAssetWriterInputPixelBufferAdaptor
        assetWriterInputPixelBufferAdaptorWithAssetWriterInput:in sourcePixelBufferAttributes:nil];
    [w addInput:in];
    [w startWriting];
    [w startSessionAtSourceTime:kCMTimeZero];
    for (int i = 0; i < 600; i++) {
        CVPixelBufferRef b = NULL;
        CVPixelBufferCreate(NULL, 320, 240, kCVPixelFormatType_32BGRA, NULL, &b);
        CVPixelBufferLockBaseAddress(b, 0);
        memset(CVPixelBufferGetBaseAddress(b), i % 256, CVPixelBufferGetDataSize(b));
        CVPixelBufferUnlockBaseAddress(b, 0);
        while (!in.readyForMoreMediaData)
            usleep(1000);
        [a appendPixelBuffer:b withPresentationTime:CMTimeMake(i, 10)];
        CVPixelBufferRelease(b);
    }
    [in markAsFinished];
    [w endSessionAtSourceTime:CMTimeMake(600, 10)];
    __block BOOL done = NO;
    [w finishWritingWithCompletionHandler:^{ done = YES; }];
    while (!done)
        usleep(1000);
    if (w.status != AVAssetWriterStatusCompleted) {
        NSLog(@"%@", w.error);
        exit(1);
    }
}

static AVPlayer *player_in(NSView *v)
{
    for (NSView *s in v.subviews)
        if ([s isKindOfClass:AVPlayerView.class])
            return ((AVPlayerView *)s).player;
    return nil;
}
static NSWindow *window(void)
{
    NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(100, 100, 800, 500)
                                              styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    w.releasedWhenClosed = NO;
    [w makeKeyAndOrderFront:nil];
    return w;
}
#define NOW CMTimeGetSeconds(p.currentTime)
#define NEAR(a, b) (fabs((a) - (b)) < 0.03)
#define SHIFT NSEventModifierFlagShift

int main(int argc, char **argv)
{
    @autoreleasepool {
        alarm(150);
        setvbuf(stdout, NULL, _IOLBF, 0);
        [App sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
        [NSApp finishLaunching];
        NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
        NSString *one = [dir stringByAppendingPathComponent:@"zażółć 1.mp4"], *bad = [dir stringByAppendingPathComponent:@"bad.mp4"];
        make_movie(one);
        [@"not a video" writeToFile:bad atomically:YES encoding:NSUTF8StringEncoding error:nil];

        char lib[PATH_MAX];
        if (argc < 2 || !realpath(argv[1], lib))
            return 2;
        void *so = dlopen(lib, RTLD_NOW);
        if (!so) { puts(dlerror()); return 1; }
        void *(*ListLoad)(void *, const char *, int) = dlsym(so, "ListLoad");
        int (*ListLoadNext)(void *, void *, const char *, int) = dlsym(so, "ListLoadNext");
        void (*ListCloseWindow)(void *) = dlsym(so, "ListCloseWindow");
        void (*ListGetDetectString)(char *, int) = dlsym(so, "ListGetDetectString");
        char detect[256];
        ListGetDetectString(detect, sizeof detect);
        CHECK(strstr(detect, "EXT=\"MP4\""));

        /* viewer window: all keys work at once */
        target = window();
        void *h = ListLoad((__bridge void *)target.contentView, one.fileSystemRepresentation, 0);
        CHECK(h != NULL);
        dlclose(so); /* as Double Commander does; the plugin has to survive it */
        NSView *v = (__bridge NSView *)h;
        AVPlayer *p = player_in(v);
        WAIT(NOW > 0.2);
        CHECK(p.rate == 1 && NOW > 0.2); /* plays by itself */
        CHECK(key(49, @" ", 0) == 0 && p.rate == 0);
        CHECK(key(115, @"", 0) == 0);
        WAIT(NEAR(NOW, 0)); CHECK(NEAR(NOW, 0));
        key(124, @"", 0); key(124, @"", 0); key(124, @"", 0); /* fast presses add up */
        WAIT(NEAR(NOW, 15)); CHECK(NEAR(NOW, 15));
        CHECK(key(124, @"", SHIFT) == 0);
        WAIT(NEAR(NOW, 45)); CHECK(NEAR(NOW, 45));
        pump(0.2);
        CHECK(key(123, @"", 0) == 0);
        WAIT(NEAR(NOW, 40)); CHECK(NEAR(NOW, 40));
        pump(0.2);
        CHECK(key(47, @".", 0) == 0);
        WAIT(NEAR(NOW, 40.1)); CHECK(NEAR(NOW, 40.1));
        CHECK(key(43, @",", 0) == 0);
        WAIT(NEAR(NOW, 40)); CHECK(NEAR(NOW, 40));
        CHECK(key(125, @"", 0) == 0 && key(125, @"", 0) == 0 && NEAR(p.volume, 0.9));
        CHECK(key(46, @"m", 0) == 0 && p.muted);
        CHECK(key(126, @"", 0) == 0 && !p.muted && NEAR(p.volume, 0.95));
        CHECK(key(30, @"]", 0) == 0 && p.rate == 0); /* does not start it */
        CHECK(key(49, @" ", 0) == 0 && p.rate == 1.25f);
        CHECK(key(33, @"[", 0) == 0 && p.rate == 1);
        key(49, @" ", 0);
        pump(0.2);
        key(124, @"", SHIFT); /* not beyond the end, and Space starts again */
        WAIT(NEAR(NOW, 60)); CHECK(NEAR(NOW, 60));
        pump(0.2);
        key(49, @" ", 0);
        WAIT(NOW < 5); CHECK(NOW < 5 && p.rate == 1);
        /* parts of the whole length */
        key(49, @" ", 0);
        pump(0.2);
        CHECK(key(23, @"5", 0) == 0);
        WAIT(NEAR(NOW, 30)); CHECK(NEAR(NOW, 30));
        CHECK(key(121, @"\uF72D", 0) == 0 && key(121, @"\uF72D", 0) == 0);
        WAIT(NEAR(NOW, 36)); CHECK(NEAR(NOW, 36));
        pump(0.2);
        CHECK(key(116, @"\uF72C", 0) == 0);
        WAIT(NEAR(NOW, 33)); CHECK(NEAR(NOW, 33));
        CHECK(key(92, @"9", NSEventModifierFlagNumericPad) == 0);
        WAIT(NEAR(NOW, 54)); CHECK(NEAR(NOW, 54));
        CHECK(key(29, @"0", 0) == 0);
        WAIT(NEAR(NOW, 0)); CHECK(NEAR(NOW, 0) && p.rate == 0);
        /* the rest belongs to Double Commander */
        CHECK(key(53, @"\e", 0) == 2);
        CHECK(key(45, @"n", 0) == 2);
        CHECK(key(124, @"", NSEventModifierFlagOption) == 2);
        CHECK(key(12, @"q", NSEventModifierFlagControl | SHIFT) == 2);
        /* clicking leaves the focus where it was */
        NSResponder *focus = target.firstResponder;
        click(NSMakePoint(400, 250));
        click(NSMakePoint(400, 30));
        CHECK(target.firstResponder == focus);
        CHECK(key(53, @"\e", 0) == 2);
        /* typing in a text field */
        NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 100, 24)];
        [target.contentView addSubview:field];
        [target makeFirstResponder:field];
        CHECK(key(49, @" ", 0) == 2);
        [field removeFromSuperview];
        [target makeFirstResponder:nil];
        /* other files */
        CHECK(ListLoadNext((__bridge void *)target.contentView, h, bad.fileSystemRepresentation, 0) == 0);
        WAIT(p.currentItem.status == AVPlayerItemStatusFailed);
        CHECK(p.currentItem.status == AVPlayerItemStatusFailed);
        CHECK(key(124, @"", 0) == 0 && key(47, @".", 0) == 0);
        pump(0.1);
        CHECK(ListLoadNext((__bridge void *)target.contentView, h, one.fileSystemRepresentation, 0) == 0);
        WAIT(NOW > 0.2); CHECK(NOW > 0.2);
        ListCloseWindow(h);
        CHECK(target.contentView.subviews.count == 0 && p.currentItem == nil);
        CHECK(key(49, @" ", 0) == 2);
        [target close];

        /* quick view: the file list keeps its keys until the video is activated */
        target = window();
        List *list = [[List alloc] initWithFrame:NSMakeRect(0, 0, 400, 500)];
        NSView *panel = [[NSView alloc] initWithFrame:NSMakeRect(400, 0, 400, 500)];
        [target.contentView addSubview:list];
        [target.contentView addSubview:panel];
        [target makeFirstResponder:list];
        h = ListLoad((__bridge void *)panel, one.fileSystemRepresentation, 0);
        v = (__bridge NSView *)h;
        p = player_in(v);
        CHECK(NEAR(p.volume, 0.95)); /* remembered */
        WAIT(NOW > 0.2);
        CHECK(key(125, @"", 0) == 2 && key(49, @" ", 0) == 2 && key(23, @"5", 0) == 2 && p.rate == 1);
        NSEventModifierFlags act = NSEventModifierFlagControl | SHIFT;
        CHECK(key(12, @"Q", act) == 0);
        CHECK(key(49, @" ", 0) == 0 && p.rate == 0);
        CHECK(target.firstResponder == list);
        CHECK(key(53, @"\e", 0) == 0); /* back to the list */
        CHECK(key(53, @"\e", 0) == 2 && key(49, @" ", 0) == 2);
        click(NSMakePoint(600, 300));
        CHECK(key(125, @"", 0) == 0 && target.firstResponder == list);
        click(NSMakePoint(200, 300));
        CHECK(key(125, @"", 0) == 2);
        ListCloseWindow(h);
        CHECK(panel.subviews.count == 0 && key(12, @"Q", act) == 2);

        [NSFileManager.defaultManager removeItemAtPath:dir error:nil];
        printf("%d checks, %d failed\n", checks, failures);
    }
    return failures != 0;
}
