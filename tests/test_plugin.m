/* Loads a plugin the way Double Commander does, into a viewer window and into a panel of a
 * larger window, and presses keys. The application class stands in for the LCL one: it sees
 * keys in sendEvent:, where Double Commander runs its shortcuts.
 *
 *     test_plugin PLUGIN [OTHER]
 *
 * With OTHER, that plugin shows a video first and keeps its event hook in front, as when
 * both plugins are loaded in Double Commander. The plugin which takes AVI files also plays
 * one, if ffmpeg is there to make it. */
#import <AVFoundation/AVFoundation.h>
#import <Cocoa/Cocoa.h>
#include <dlfcn.h>
#include "../src/vkstate.h"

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

/* An MPEG-4 Part 2 AVI, as from DivX or Xvid, which macOS cannot play. NO without ffmpeg. */
static BOOL make_avi(NSString *path)
{
    NSTask *t = [NSTask new];
    t.executableURL = [NSURL fileURLWithPath:@"/usr/bin/env"];
    t.arguments = @[ @"ffmpeg", @"-loglevel", @"error", @"-f", @"lavfi", @"-i", @"testsrc=duration=20:size=320x240:rate=25",
                     @"-c:v", @"mpeg4", @"-vtag", @"XVID", @"-y", path ];
    t.standardError = NSFileHandle.fileHandleWithNullDevice;
    if (![t launchAndReturnError:nil])
        return NO;
    [t waitUntilExit];
    return t.terminationStatus == 0;
}

static NSWindow *window(void)
{
    NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(100, 100, 800, 500)
                                              styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    w.releasedWhenClosed = NO;
    [w makeKeyAndOrderFront:nil];
    return w;
}

typedef struct {
    void *(*load)(void *, const char *, int);
    int (*loadNext)(void *, void *, const char *, int);
    void (*close)(void *);
    void (*detect)(char *, int);
    void (*state)(void *, VKState *);
} Plugin;

static int open_plugin(const char *file, Plugin *p)
{
    char lib[PATH_MAX];
    if (!realpath(file, lib))
        return 0;
    void *so = dlopen(lib, RTLD_NOW);
    if (!so) {
        puts(dlerror());
        return 0;
    }
    p->load = dlsym(so, "ListLoad");
    p->loadNext = dlsym(so, "ListLoadNext");
    p->close = dlsym(so, "ListCloseWindow");
    p->detect = dlsym(so, "ListGetDetectString");
    p->state = dlsym(so, "VKGetState");
    dlclose(so); /* as Double Commander does; the plugin has to survive it */
    return p->load && p->loadNext && p->close && p->detect && p->state;
}

static Plugin P;
static void *h;
static VKState state(void)
{
    VKState s;
    P.state(h, &s);
    return s;
}
#define NOW state().position
#define RATE state().rate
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

        if (argc < 2 || !open_plugin(argv[1], &P))
            return 2;
        printf("%s\n", argv[1]);
        char detect[512];
        P.detect(detect, sizeof detect);
        BOOL takesAvi = strstr(detect, "EXT=\"AVI\"") != NULL;
        CHECK(takesAvi || strstr(detect, "EXT=\"MP4\""));

        if (argc > 2) { /* the other plugin hooks the events first */
            Plugin other;
            if (!open_plugin(argv[2], &other))
                return 2;
            target = window();
            void *o = other.load((__bridge void *)target.contentView, one.fileSystemRepresentation, 0);
            CHECK(o != NULL);
            pump(0.5);
            other.close(o);
            [target close];
        }

        /* viewer window: all keys work at once */
        target = window();
        h = P.load((__bridge void *)target.contentView, one.fileSystemRepresentation, 0);
        CHECK(h != NULL);
        WAIT(NOW > 0.2);
        CHECK(RATE == 1 && NOW > 0.2); /* plays by itself */
        CHECK(!state().failed && NEAR(state().duration, 60));
        CHECK(key(49, @" ", 0) == 0 && RATE == 0);
        CHECK(key(115, @"", 0) == 0);
        WAIT(NEAR(NOW, 0)); CHECK(NEAR(NOW, 0));
        key(124, @"", 0); key(124, @"", 0); key(124, @"", 0); /* fast presses add up */
        WAIT(NEAR(NOW, 15)); CHECK(NEAR(NOW, 15));
        CHECK(key(124, @"", SHIFT) == 0);
        WAIT(NEAR(NOW, 45)); CHECK(NEAR(NOW, 45));
        pump(0.2);
        CHECK(key(123, @"", 0) == 0);
        WAIT(NEAR(NOW, 40)); CHECK(NEAR(NOW, 40));
        pump(0.2);
        CHECK(key(47, @".", 0) == 0);
        WAIT(NEAR(NOW, 40.1)); CHECK(NEAR(NOW, 40.1));
        CHECK(key(43, @",", 0) == 0);
        WAIT(NEAR(NOW, 40)); CHECK(NEAR(NOW, 40));
        CHECK(key(125, @"", 0) == 0 && key(125, @"", 0) == 0 && NEAR(state().volume, 0.9));
        CHECK(key(46, @"m", 0) == 0 && state().muted);
        CHECK(key(126, @"", 0) == 0 && !state().muted && NEAR(state().volume, 0.95));
        CHECK(key(30, @"]", 0) == 0 && RATE == 0); /* does not start it */
        CHECK(key(49, @" ", 0) == 0 && RATE == 1.25);
        CHECK(key(33, @"[", 0) == 0 && RATE == 1);
        key(49, @" ", 0);
        pump(0.2);
        key(124, @"", SHIFT); /* not beyond the end (the last frame), and Space starts again */
        WAIT(NOW > 59.85); CHECK(NOW > 59.85);
        pump(0.2);
        key(49, @" ", 0);
        WAIT(NOW < 5); CHECK(NOW < 5 && RATE == 1);
        /* parts of the whole length */
        key(49, @" ", 0);
        pump(0.2);
        CHECK(key(23, @"5", 0) == 0);
        WAIT(NEAR(NOW, 30)); CHECK(NEAR(NOW, 30));
        CHECK(key(92, @"9", NSEventModifierFlagNumericPad) == 0);
        WAIT(NEAR(NOW, 54)); CHECK(NEAR(NOW, 54));
        CHECK(key(29, @"0", 0) == 0);
        WAIT(NEAR(NOW, 0)); CHECK(NEAR(NOW, 0) && RATE == 0);
        /* the rest belongs to Double Commander */
        CHECK(key(53, @"\e", 0) == 2);
        CHECK(key(45, @"n", 0) == 2);
        CHECK(key(124, @"", NSEventModifierFlagOption) == 2);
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
        CHECK(P.loadNext((__bridge void *)target.contentView, h, bad.fileSystemRepresentation, 0) == 0);
        WAIT(state().failed);
        CHECK(state().failed);
        CHECK(key(124, @"", 0) == 0 && key(47, @".", 0) == 0);
        pump(0.1);
        CHECK(P.loadNext((__bridge void *)target.contentView, h, one.fileSystemRepresentation, 0) == 0);
        WAIT(NOW > 0.2); CHECK(NOW > 0.2 && !state().failed);
        if (takesAvi) {
            NSString *avi = [dir stringByAppendingPathComponent:@"xvid.avi"];
            if (make_avi(avi)) {
                CHECK(P.loadNext((__bridge void *)target.contentView, h, avi.fileSystemRepresentation, 0) == 0);
                WAIT(NOW > 0.5); CHECK(NOW > 0.5 && RATE == 1 && NEAR(state().duration, 20));
                key(23, @"5", 0); /* seeking in an AVI */
                WAIT(NOW >= 10); CHECK(NOW >= 10 && NOW < 11);
            } else {
                puts("no ffmpeg: AVI not tested");
            }
        }
        P.close(h);
        CHECK(target.contentView.subviews.count == 0);
        CHECK(key(49, @" ", 0) == 2);
        [target close];

        /* quick view: the file list keeps its keys until the video is activated */
        target = window();
        List *list = [[List alloc] initWithFrame:NSMakeRect(0, 0, 400, 500)];
        NSView *panel = [[NSView alloc] initWithFrame:NSMakeRect(400, 0, 400, 500)];
        [target.contentView addSubview:list];
        [target.contentView addSubview:panel];
        [target makeFirstResponder:list];
        h = P.load((__bridge void *)panel, one.fileSystemRepresentation, 0);
        CHECK(NEAR(state().volume, 0.95)); /* remembered */
        WAIT(NOW > 0.2);
        CHECK(key(125, @"", 0) == 2 && key(49, @" ", 0) == 2 && key(23, @"5", 0) == 2 && RATE == 1);
        NSEventModifierFlags act = NSEventModifierFlagControl | SHIFT;
        CHECK(key(12, @"Q", act) == 0);
        CHECK(key(49, @" ", 0) == 0 && RATE == 0);
        CHECK(target.firstResponder == list);
        CHECK(key(53, @"\e", 0) == 0); /* back to the list */
        CHECK(key(53, @"\e", 0) == 2 && key(49, @" ", 0) == 2);
        click(NSMakePoint(600, 300));
        CHECK(key(125, @"", 0) == 0 && target.firstResponder == list);
        click(NSMakePoint(200, 300));
        CHECK(key(125, @"", 0) == 2);
        P.close(h);
        CHECK(panel.subviews.count == 0 && key(12, @"Q", act) == 2);

        [NSFileManager.defaultManager removeItemAtPath:dir error:nil];
        printf("%d checks, %d failed\n", checks, failures);
    }
    return failures != 0;
}
