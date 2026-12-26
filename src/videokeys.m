/* Video Keys: a Double Commander viewer plugin (WLX) for macOS which plays videos
 * and can be controlled with the keyboard.
 *
 * Double Commander (LCL) runs its shortcuts in its own -[NSApplication sendEvent:],
 * before Cocoa delivers a key to a view, and stops looking at them when the focus is
 * in a view it did not create. So the plugin never takes the focus. It looks at the
 * events before Double Commander does, takes its own keys and leaves the rest. */
#import <AVKit/AVKit.h>
#import <AVFoundation/AVFoundation.h>
#import <Cocoa/Cocoa.h>
#include <dlfcn.h>
#import <objc/runtime.h>

#define EXPORT __attribute__((visibility("default")))

enum { KEY_SPACE = 49, KEY_ESC = 53, KEY_HOME = 115, KEY_PAGE_UP, KEY_PAGE_DOWN = 121,
       KEY_LEFT = 123, KEY_RIGHT, KEY_DOWN, KEY_UP };

/* Kept until Double Commander quits, so that the next video is as loud as this one. */
static float volume = 1;
static BOOL muted;

/* ---------- views ---------- */

@interface VKPlayerView : AVPlayerView
@end

@implementation VKPlayerView
- (BOOL)acceptsFirstResponder { return NO; }
@end

@interface VKView : NSView
@property(nonatomic) BOOL active; /* in the quick view panel: the keys control the video */
@end

@implementation VKView {
    __weak NSView *_parent;
    VKPlayerView *_playerView;
    AVPlayer *_player;
    NSTextField *_label;
    NSView *_frame;
    float _speed;
    int _seeking; /* seeks in progress, to _target */
    double _target;
}

- (instancetype)initWithParent:(NSView *)parent
{
    if (!(self = [super initWithFrame:parent.bounds]))
        return nil;
    _parent = parent;
    _speed = 1;
    _player = [AVPlayer new];
    _player.volume = volume;
    _player.muted = muted;
    [_player addObserver:self forKeyPath:@"currentItem.status" options:0 context:NULL];

    _playerView = [[VKPlayerView alloc] initWithFrame:self.bounds];
    _playerView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    _playerView.controlsStyle = AVPlayerViewControlsStyleInline;
    _playerView.player = _player;
    [self addSubview:_playerView];

    _frame = [[NSView alloc] initWithFrame:self.bounds];
    _frame.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    _frame.wantsLayer = YES;
    _frame.layer.borderWidth = 3;
    _frame.hidden = YES;
    [self addSubview:_frame];

    _label = [NSTextField labelWithString:@""];
    _label.font = [NSFont monospacedDigitSystemFontOfSize:16 weight:NSFontWeightMedium];
    _label.textColor = NSColor.whiteColor;
    _label.drawsBackground = YES;
    _label.backgroundColor = [NSColor colorWithWhite:0 alpha:0.7];
    _label.hidden = YES;
    [self addSubview:_label];
    return self;
}

/* Only the player gets clicks, not the frame and the label above it. */
- (NSView *)hitTest:(NSPoint)point
{
    if (self.hidden || !NSPointInRect(point, self.frame))
        return nil;
    return [_playerView hitTest:[self convertPoint:point fromView:self.superview]];
}

- (void)layout
{
    [super layout];
    [self placeLabel];
}

- (void)placeLabel
{
    [_label sizeToFit];
    NSSize s = _label.frame.size;
    s.width = MIN(s.width, MAX(0, self.bounds.size.width - 24));
    _label.frame = NSMakeRect(12, self.bounds.size.height - s.height - 12, s.width, s.height);
}

- (void)show:(NSString *)text
{
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(hideLabel) object:nil];
    _label.stringValue = [NSString stringWithFormat:@" %@ ", text];
    _label.hidden = NO;
    [self placeLabel];
}

- (void)flash:(NSString *)text
{
    [self show:text];
    [self performSelector:@selector(hideLabel) withObject:nil afterDelay:1.2];
}

- (void)hideLabel { _label.hidden = YES; }

- (void)setActive:(BOOL)active
{
    _active = active;
    _frame.layer.borderColor = NSColor.controlAccentColor.CGColor;
    _frame.hidden = !active || self.standalone;
}

/* In a viewer window (F3), not in the quick view panel. The viewer form is the content of
 * its window, while the quick view is a form inside of the main one. */
- (BOOL)standalone
{
    NSView *content = self.window.contentView;
    return content && (_parent == content || _parent.enclosingScrollView == content);
}

- (BOOL)takesKeys
{
    if (!self.standalone)
        return self.active;
    return ![self.window.firstResponder isKindOfClass:NSText.class]; /* somebody is typing */
}

/* ---------- playing ---------- */

- (void)load:(NSString *)path
{
    [self hideLabel];
    AVPlayerItem *item = [AVPlayerItem playerItemWithURL:[NSURL fileURLWithPath:path]];
    item.audioTimePitchAlgorithm = AVAudioTimePitchAlgorithmTimeDomain; /* same pitch at any speed */
    _seeking = 0;
    [_player replaceCurrentItemWithPlayerItem:item];
    [self play];
}

- (void)close
{
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    volume = _player.volume; /* may have been changed with the mouse */
    muted = _player.muted;
    [_player removeObserver:self forKeyPath:@"currentItem.status"];
    [_player pause];
    [_player replaceCurrentItemWithPlayerItem:nil];
    _playerView.player = nil;
    [self removeFromSuperview];
}

- (void)observeValueForKeyPath:(NSString *)path ofObject:(id)object
                        change:(NSDictionary *)change context:(void *)context
{
    dispatch_async(dispatch_get_main_queue(), ^{
        AVPlayerItem *item = self->_player.currentItem;
        if (item.status == AVPlayerItemStatusFailed)
            [self show:[@"Cannot play: " stringByAppendingString:
                                             item.error.localizedDescription ?: @"unknown error"]];
    });
}

/* Seconds; 0 while it is not known. */
- (double)duration
{
    CMTime d = _player.currentItem.duration;
    return CMTIME_IS_NUMERIC(d) ? CMTimeGetSeconds(d) : 0;
}

- (double)position
{
    CMTime t = _player.currentTime;
    return _seeking ? _target : CMTIME_IS_NUMERIC(t) ? CMTimeGetSeconds(t) : 0;
}

- (void)play
{
    if (@available(macOS 13.0, *))
        _player.defaultRate = _speed; /* for the button */
    _player.rate = _speed;
}

- (void)togglePlay
{
    if (_player.rate != 0) {
        [_player pause];
        return;
    }
    if (self.duration > 0 && self.position >= self.duration - 0.05)
        [self seekTo:0];
    [self play];
}

static NSString *clock_text(double seconds)
{
    int s = (int)seconds;
    return s >= 3600 ? [NSString stringWithFormat:@"%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60]
                     : [NSString stringWithFormat:@"%d:%02d", s / 60, s % 60];
}

- (void)seekTo:(double)seconds
{
    AVPlayerItem *item = _player.currentItem;
    if (item.status != AVPlayerItemStatusReadyToPlay)
        return;
    double end = self.duration;
    if (end > 0)
        seconds = MIN(seconds, end);
    /* Presses during a seek add up, instead of starting from the old position */
    _target = MAX(0, seconds);
    _seeking++;
    [_player seekToTime:CMTimeMakeWithSeconds(_target, 60000)
          toleranceBefore:kCMTimeZero
           toleranceAfter:kCMTimeZero
        completionHandler:^(BOOL finished) {
          dispatch_async(dispatch_get_main_queue(), ^{
              if (self->_player.currentItem == item && self->_seeking > 0)
                  self->_seeking--;
          });
        }];
    [self flash:end > 0 ? [NSString stringWithFormat:@"%@ / %@", clock_text(_target), clock_text(end)]
                        : clock_text(_target)];
}

/* From from (a position in seconds) by a part of the whole length */
- (void)seekFrom:(double)from by:(double)part
{
    if (self.duration > 0)
        [self seekTo:from + part * self.duration];
}

- (void)step:(NSInteger)frames
{
    [_player pause];
    [_player.currentItem stepByCount:frames];
}

- (void)changeVolume:(float)delta
{
    _player.volume = MAX(0, MIN(1, roundf((_player.volume + delta) * 20) / 20));
    if (delta > 0)
        _player.muted = NO;
    [self showVolume];
}

- (void)showVolume
{
    [self flash:_player.muted ? @"Muted"
                              : [NSString stringWithFormat:@"Volume %.0f%%", _player.volume * 100]];
}

- (void)changeSpeed:(float)delta
{
    _speed = MAX(0.25f, MIN(3, _speed + delta));
    if (@available(macOS 13.0, *))
        _player.defaultRate = _speed;
    if (_player.rate != 0)
        _player.rate = _speed;
    [self flash:[NSString stringWithFormat:@"Speed %g×", _speed]];
}

/* Returns whether it was one of our keys. */
- (BOOL)handleKey:(NSEvent *)event
{
    NSEventModifierFlags mods = event.modifierFlags;
    if (mods & (NSEventModifierFlagCommand | NSEventModifierFlagControl | NSEventModifierFlagOption))
        return NO;
    BOOL shift = (mods & NSEventModifierFlagShift) != 0;
    double skip = shift ? 30 : 5;

    if (event.keyCode == KEY_LEFT || event.keyCode == KEY_RIGHT) {
        [self seekTo:self.position + (event.keyCode == KEY_LEFT ? -skip : skip)];
        return YES;
    }
    if (shift)
        return NO;
    switch (event.keyCode) {
    case KEY_SPACE:
        if (!event.isARepeat)
            [self togglePlay];
        return YES;
    case KEY_UP: [self changeVolume:0.05f]; return YES;
    case KEY_DOWN: [self changeVolume:-0.05f]; return YES;
    case KEY_HOME: [self seekTo:0]; return YES;
    case KEY_PAGE_UP: [self seekFrom:self.position by:-0.05]; return YES;
    case KEY_PAGE_DOWN: [self seekFrom:self.position by:0.05]; return YES;
    case KEY_ESC: /* in a viewer window it closes the window */
        if (self.standalone)
            return NO;
        self.active = NO;
        return YES;
    }
    NSString *c = event.charactersIgnoringModifiers.lowercaseString;
    unichar digit = c.length == 1 ? [c characterAtIndex:0] : 0;
    if (digit >= '0' && digit <= '9') {
        [self seekFrom:0 by:(digit - '0') / 10.0];
    } else if ([c isEqualToString:@"m"]) {
        if (!event.isARepeat) {
            _player.muted = !_player.muted;
            [self showVolume];
        }
    } else if ([c isEqualToString:@","]) {
        [self step:-1];
    } else if ([c isEqualToString:@"."]) {
        [self step:1];
    } else if ([c isEqualToString:@"["]) {
        [self changeSpeed:-0.25f];
    } else if ([c isEqualToString:@"]"]) {
        [self changeSpeed:0.25f];
    } else {
        return NO;
    }
    return YES;
}

@end

/* ---------- events ---------- */

static NSHashTable<VKView *> *views; /* weak */
static void (*original_send_event)(id, SEL, NSEvent *);
static BOOL taken[256]; /* keys pressed for us: their release is not for the others either */

static VKView *view_in(NSWindow *window)
{
    for (VKView *v in views)
        if (window && v.window == window && !v.hiddenOrHasHiddenAncestor)
            return v;
    return nil;
}

/* Ctrl+Shift+Q, next to Ctrl+Q which opens the quick view */
static BOOL is_activation_key(NSEvent *event)
{
    NSEventModifierFlags all = NSEventModifierFlagCommand | NSEventModifierFlagControl |
                               NSEventModifierFlagOption | NSEventModifierFlagShift;
    return (event.modifierFlags & all) == (NSEventModifierFlagControl | NSEventModifierFlagShift) &&
           [event.charactersIgnoringModifiers.lowercaseString isEqualToString:@"q"];
}

static BOOL take_key(NSEvent *event)
{
    unsigned short code = event.keyCode & 0xFF;
    if (event.type == NSEventTypeKeyUp) {
        BOOL was = taken[code];
        taken[code] = NO;
        return was;
    }
    VKView *v = view_in(event.window ?: NSApp.keyWindow);
    BOOL take = NO;
    if (v && !v.standalone && is_activation_key(event)) {
        if (!event.isARepeat)
            v.active = !v.active;
        take = YES;
    } else if (v.takesKeys) {
        take = [v handleKey:event];
    }
    taken[code] = take;
    return take;
}

static void send_event(id self, SEL cmd, NSEvent *event)
{
    NSEventType type = event.type;
    if ((type == NSEventTypeKeyDown || type == NSEventTypeKeyUp) && take_key(event))
        return;
    NSWindow *window = event.window;
    VKView *v = type == NSEventTypeLeftMouseDown ? view_in(window) : nil;
    if (!v) {
        original_send_event(self, cmd, event);
        return;
    }
    v.active = NSPointInRect([v convertPoint:event.locationInWindow fromView:nil], v.bounds);
    NSResponder *before = window.firstResponder;
    original_send_event(self, cmd, event);
    /* The player's controls must not keep the focus, see above */
    NSResponder *now = window.firstResponder;
    if (now != before && [now isKindOfClass:NSView.class] && [(NSView *)now isDescendantOf:v])
        [window makeFirstResponder:before];
}

static void install(void)
{
    if (views)
        return;
    views = [NSHashTable weakObjectsHashTable];
    /* Double Commander unloads plugins, but this code has to stay */
    Dl_info info;
    if (dladdr((void *)install, &info))
        dlopen(info.dli_fname, RTLD_NOW | RTLD_NODELETE);
    Class app = object_getClass(NSApp);
    Method m = class_getInstanceMethod(app, @selector(sendEvent:));
    original_send_event = (void (*)(id, SEL, NSEvent *))method_getImplementation(m);
    class_replaceMethod(app, @selector(sendEvent:), (IMP)send_event, method_getTypeEncoding(m));
}

/* ---------- plugin interface ---------- */

EXPORT void *ListLoad(void *parent, char *file, int flags)
{
    (void)flags;
    @autoreleasepool {
        NSString *path = file ? [NSFileManager.defaultManager
                                    stringWithFileSystemRepresentation:file length:strlen(file)] : nil;
        if (!parent || !path)
            return NULL;
        install();
        NSView *container = (__bridge NSView *)parent;
        VKView *v = [[VKView alloc] initWithParent:container];
        [container addSubview:v];
        [views addObject:v];
        [v load:path];
        return (void *)CFBridgingRetain(v);
    }
}

EXPORT int ListLoadNext(void *parent, void *plugin, char *file, int flags)
{
    (void)parent, (void)flags;
    @autoreleasepool {
        NSString *path = [NSFileManager.defaultManager stringWithFileSystemRepresentation:file
                                                                                   length:strlen(file)];
        if (!path)
            return 1; /* LISTPLUGIN_ERROR */
        [(__bridge VKView *)plugin load:path];
        return 0;
    }
}

EXPORT void ListCloseWindow(void *plugin)
{
    @autoreleasepool {
        VKView *v = CFBridgingRelease(plugin);
        [views removeObject:v];
        [v close];
    }
}

EXPORT void ListGetDetectString(char *out, int maxlen)
{
    strlcpy(out, "EXT=\"MP4\" | EXT=\"M4V\" | EXT=\"MOV\"", (size_t)maxlen);
}
