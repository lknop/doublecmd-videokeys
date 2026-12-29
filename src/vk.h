/* What the keys need from a player. vk.m is the same in both plugins; each one has its own
 * engine: engine_av.m (AVFoundation) or engine_mpv.m (libmpv). */
#import <Cocoa/Cocoa.h>

/* Both plugins can be loaded into Double Commander at the same time, and Objective-C
 * classes are global to the process: the shared ones need their own names in each. */
#ifdef VK_MPV
#define VKView VKMpvView
#define VKEngine VKMpvEngine
#endif

@protocol VKEngine <NSObject>
@property(readonly) NSView *view; /* shows the video and gets the clicks */
@property(copy) void (^onError)(NSString *message);

- (void)load:(NSString *)path;
- (void)close;

@property(readonly) BOOL ready;  /* loaded: it can seek */
@property(readonly) BOOL failed; /* it cannot play the file */
@property(readonly) double duration; /* seconds; 0 while it is not known */
@property(readonly) double position; /* seconds */
@property(readonly) BOOL playing;
@property(readonly) BOOL atEnd; /* on the last frame */

- (void)playAtSpeed:(float)speed;
- (void)pause;
- (void)setSpeed:(float)speed; /* now if it plays, else when it starts */
/* Exact. done runs on the main thread when the seek has finished, only for this file. */
- (void)seekTo:(double)seconds done:(void (^)(void))done;
- (void)step:(NSInteger)frames; /* pauses */

@property float volume; /* 0 ... 1 */
@property BOOL muted;
@end

/* Each engine: a player whose view fills frame, or nil and why it cannot run. */
id<VKEngine> vk_engine_new(NSRect frame, NSString **why);
/* Each engine: the files it takes, for Double Commander. */
extern const char *const vk_detect_string;
