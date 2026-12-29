/* The player of Video Keys for mpv: libmpv, for what macOS cannot play itself (AVI, MKV, ...).
 *
 * libmpv is loaded when the first video opens, not linked: without it the plugin still loads
 * and says what is missing. mpv draws into an OpenGL view through its render API. It reads
 * the file as it plays, also on a network share, with a limited read-ahead. */
#define GL_SILENCE_DEPRECATION
#import <OpenGL/gl3.h>
#import "vk.h"
#include <dlfcn.h>
#include <mpv/client.h>
#include <mpv/render_gl.h>

const char *const vk_detect_string =
    "EXT=\"AVI\" | EXT=\"MKV\" | EXT=\"WEBM\" | EXT=\"WMV\" | EXT=\"ASF\" | EXT=\"FLV\" | EXT=\"MPG\" | "
    "EXT=\"MPEG\" | EXT=\"VOB\" | EXT=\"TS\" | EXT=\"MTS\" | EXT=\"M2TS\" | EXT=\"OGV\" | EXT=\"3GP\" | "
    "EXT=\"DIVX\" | EXT=\"RM\" | EXT=\"RMVB\"";

/* ---------- libmpv ---------- */

#define MPV_FUNCTIONS(X) \
    X(mpv_client_api_version) X(mpv_create) X(mpv_initialize) X(mpv_terminate_destroy) \
    X(mpv_set_option_string) X(mpv_command) X(mpv_command_async) X(mpv_set_property) \
    X(mpv_get_property) X(mpv_wait_event) X(mpv_set_wakeup_callback) X(mpv_error_string) \
    X(mpv_render_context_create) X(mpv_render_context_set_update_callback) \
    X(mpv_render_context_update) X(mpv_render_context_render) X(mpv_render_context_free)
#define DECLARE(f) static __typeof__(&f) p_##f;
MPV_FUNCTIONS(DECLARE)

/* nil when loaded, else what the user should know. */
static NSString *load_libmpv(void)
{
    static BOOL tried;
    static NSString *problem;
    if (tried)
        return problem;
    tried = YES;
    const char *paths[] = {"/opt/homebrew/lib/libmpv.2.dylib", "/usr/local/lib/libmpv.2.dylib",
                           "/opt/local/lib/libmpv.2.dylib", "libmpv.2.dylib"};
    void *lib = NULL;
    for (size_t i = 0; !lib && i < sizeof paths / sizeof *paths; i++)
        lib = dlopen(paths[i], RTLD_NOW | RTLD_LOCAL);
    if (!lib)
        return problem = @"Needs mpv: brew install mpv";
#define LOOKUP(f) \
    if (!(p_##f = (__typeof__(&f))dlsym(lib, #f))) \
        return problem = @"This mpv is too old: brew upgrade mpv";
    MPV_FUNCTIONS(LOOKUP)
    if (p_mpv_client_api_version() >> 16 != MPV_CLIENT_API_VERSION >> 16)
        return problem = @"This mpv does not fit: update mpv and the plugin";
    return nil;
}

static void *gl_function(void *ctx, const char *name)
{
    (void)ctx;
    static void *gl;
    if (!gl)
        gl = dlopen("/System/Library/Frameworks/OpenGL.framework/OpenGL", RTLD_LAZY | RTLD_LOCAL);
    return gl ? dlsym(gl, name) : NULL;
}

/* ---------- view ---------- */

@interface VKMpvGLView : NSOpenGLView
@property(nonatomic) mpv_render_context *render;
@end

@implementation VKMpvGLView

- (BOOL)acceptsFirstResponder { return NO; }
- (BOOL)isOpaque { return YES; }

- (void)drawRect:(NSRect)dirty
{
    (void)dirty;
    [self.openGLContext makeCurrentContext];
    NSSize size = [self convertSizeToBacking:self.bounds.size];
    if (_render) {
        /* Layer-backed, AppKit draws into its own framebuffer: whichever is bound now */
        GLint fb = 0;
        glGetIntegerv(GL_FRAMEBUFFER_BINDING, &fb);
        mpv_opengl_fbo fbo = {.fbo = fb, .w = (int)size.width, .h = (int)size.height};
        int flip = 1, block = 0;
        mpv_render_param params[] = {{MPV_RENDER_PARAM_OPENGL_FBO, &fbo},
                                     {MPV_RENDER_PARAM_FLIP_Y, &flip},
                                     {MPV_RENDER_PARAM_BLOCK_FOR_TARGET_TIME, &block}, /* not on the main thread */
                                     {0}};
        p_mpv_render_context_update(_render);
        p_mpv_render_context_render(_render, params);
    } else {
        glClearColor(0, 0, 0, 1);
        glClear(GL_COLOR_BUFFER_BIT);
    }
    [self.openGLContext flushBuffer];
}

@end

/* ---------- player ---------- */

@class VKMpvPlayer;

/* Handed to mpv for its callbacks, which come from its threads: they go on in the main
 * thread, and do nothing once the player is gone. */
@interface VKMpvRelay : NSObject
@property(weak) VKMpvPlayer *player;
@end

@implementation VKMpvRelay
@end

@interface VKMpvPlayer : NSObject <VKEngine>
- (instancetype)initWithFrame:(NSRect)frame problem:(NSString **)why;
- (void)drain;
- (void)redraw;
@end

static void wakeup(void *ctx)
{
    VKMpvRelay *relay = (__bridge VKMpvRelay *)ctx;
    dispatch_async(dispatch_get_main_queue(), ^{ [relay.player drain]; });
}

static void update(void *ctx)
{
    VKMpvRelay *relay = (__bridge VKMpvRelay *)ctx;
    dispatch_async(dispatch_get_main_queue(), ^{ [relay.player redraw]; });
}

enum { REPLY_SEEK = 1 };

@implementation VKMpvPlayer {
    mpv_handle *_mpv;
    mpv_render_context *_render;
    VKMpvGLView *_view;
    VKMpvRelay *_relay;
    NSMutableArray<void (^)(void)> *_seeks; /* waiting for the end of a seek */
    BOOL _ready, _failed;
}
@synthesize onError = _onError;

- (instancetype)initWithFrame:(NSRect)frame problem:(NSString **)why
{
    if (!(self = [super init]))
        return nil;
    _seeks = [NSMutableArray new];
    if (!(_mpv = p_mpv_create())) {
        *why = @"mpv does not start";
        return nil;
    }
    const char *options[][2] = {
        {"config", "no"}, /* not the user's mpv.conf, whose keys and look are for mpv itself */
        {"terminal", "no"},
        {"vo", "libmpv"},
        {"hwdec", "auto-safe"},
        {"keep-open", "yes"}, /* stays on the last frame */
        {"idle", "yes"},
        {"hr-seek", "yes"}, /* exact */
        {"input-default-bindings", "no"},
        {"input-vo-keyboard", "no"},
        /* Network shares: read ahead, but not much of the file */
        {"demuxer-max-bytes", "32MiB"},
        {"demuxer-max-back-bytes", "16MiB"},
        {"audio-client-name", "Double Commander"},
    };
    for (size_t i = 0; i < sizeof options / sizeof *options; i++)
        p_mpv_set_option_string(_mpv, options[i][0], options[i][1]);
    if (p_mpv_initialize(_mpv) < 0) {
        *why = @"mpv does not start";
        return nil;
    }

    NSOpenGLPixelFormatAttribute attributes[] = {
        NSOpenGLPFAOpenGLProfile, NSOpenGLProfileVersion3_2Core, NSOpenGLPFADoubleBuffer,
        NSOpenGLPFAAllowOfflineRenderers, 0};
    NSOpenGLPixelFormat *format = [[NSOpenGLPixelFormat alloc] initWithAttributes:attributes];
    _view = format ? [[VKMpvGLView alloc] initWithFrame:frame pixelFormat:format] : nil;
    if (!_view) {
        *why = @"No OpenGL for mpv";
        return nil;
    }
    _view.wantsBestResolutionOpenGLSurface = YES;
    [_view.openGLContext makeCurrentContext];
    GLint interval = 1;
    [_view.openGLContext setValues:&interval forParameter:NSOpenGLContextParameterSwapInterval];
    mpv_opengl_init_params gl = {.get_proc_address = gl_function};
    mpv_render_param params[] = {{MPV_RENDER_PARAM_API_TYPE, (void *)MPV_RENDER_API_TYPE_OPENGL},
                                 {MPV_RENDER_PARAM_OPENGL_INIT_PARAMS, &gl},
                                 {0}};
    if (p_mpv_render_context_create(&_render, _mpv, params) < 0) {
        *why = @"mpv cannot draw here";
        return nil;
    }
    _view.render = _render;

    _relay = [VKMpvRelay new];
    _relay.player = self;
    p_mpv_set_wakeup_callback(_mpv, wakeup, (__bridge void *)_relay);
    p_mpv_render_context_set_update_callback(_render, update, (__bridge void *)_relay);
    return self;
}

- (void)dealloc { [self close]; }

- (NSView *)view { return _view; }

- (void)close
{
    if (!_mpv)
        return;
    p_mpv_set_wakeup_callback(_mpv, NULL, NULL);
    if (_render) {
        p_mpv_render_context_set_update_callback(_render, NULL, NULL);
        [_view.openGLContext makeCurrentContext];
        _view.render = NULL;
        p_mpv_render_context_free(_render); /* before the player, with its context current */
        _render = NULL;
    }
    p_mpv_terminate_destroy(_mpv);
    _mpv = NULL;
    [_seeks removeAllObjects];
}

- (void)redraw { [_view setNeedsDisplay:YES]; }

- (void)finishSeeks
{
    NSArray *done = [_seeks copy];
    [_seeks removeAllObjects];
    for (void (^d)(void) in done)
        d();
}

- (void)drain
{
    while (_mpv) {
        mpv_event *e = p_mpv_wait_event(_mpv, 0);
        if (e->event_id == MPV_EVENT_NONE)
            break;
        switch (e->event_id) {
        case MPV_EVENT_FILE_LOADED:
            _ready = YES;
            _failed = NO;
            break;
        case MPV_EVENT_END_FILE: {
            mpv_event_end_file *end = e->data;
            if (end->reason == MPV_END_FILE_REASON_ERROR) {
                _ready = NO;
                _failed = YES;
                [self finishSeeks];
                if (_onError)
                    _onError(@(p_mpv_error_string(end->error)));
            }
            break;
        }
        case MPV_EVENT_PLAYBACK_RESTART: /* after a seek, also when paused */
            [self finishSeeks];
            break;
        case MPV_EVENT_COMMAND_REPLY:
            if (e->reply_userdata == REPLY_SEEK && e->error < 0) /* no restart will come */
                [self finishSeeks];
            break;
        default:
            break;
        }
    }
}

/* ---------- properties ---------- */

- (double)number:(const char *)name
{
    double v = 0;
    return _mpv && p_mpv_get_property(_mpv, name, MPV_FORMAT_DOUBLE, &v) >= 0 ? v : 0;
}

- (void)setNumber:(const char *)name to:(double)v
{
    if (_mpv)
        p_mpv_set_property(_mpv, name, MPV_FORMAT_DOUBLE, &v);
}

- (BOOL)flag:(const char *)name
{
    int v = 0;
    return _mpv && p_mpv_get_property(_mpv, name, MPV_FORMAT_FLAG, &v) >= 0 && v;
}

- (void)setFlag:(const char *)name to:(BOOL)on
{
    int v = on;
    if (_mpv)
        p_mpv_set_property(_mpv, name, MPV_FORMAT_FLAG, &v);
}

- (void)command:(const char **)args
{
    if (_mpv)
        p_mpv_command(_mpv, args);
}

/* ---------- VKEngine ---------- */

- (void)load:(NSString *)path
{
    _ready = _failed = NO;
    [_seeks removeAllObjects];
    const char *args[] = {"loadfile", path.fileSystemRepresentation, "replace", NULL};
    [self command:args];
}

- (BOOL)ready { return _ready; }
- (BOOL)failed { return _failed; }
- (double)duration { return [self number:"duration"]; }
- (double)position { return [self number:"time-pos"]; }
- (BOOL)playing { return _mpv && !_failed && ![self flag:"pause"]; }

/* On the last frame, which starts one frame before the end */
- (BOOL)atEnd
{
    if ([self flag:"eof-reached"])
        return YES;
    double end = self.duration, fps = [self number:"container-fps"];
    return end > 0 && self.position >= end - (fps > 0 ? 1.5 / fps : 0.05);
}

- (void)playAtSpeed:(float)speed
{
    [self setNumber:"speed" to:speed];
    [self setFlag:"pause" to:NO];
}

- (void)pause { [self setFlag:"pause" to:YES]; }

- (void)setSpeed:(float)speed { [self setNumber:"speed" to:speed]; }

- (void)seekTo:(double)seconds done:(void (^)(void))done
{
    if (!_mpv)
        return;
    [_seeks addObject:[done copy]];
    char target[32];
    snprintf(target, sizeof target, "%.6f", seconds);
    const char *args[] = {"seek", target, "absolute+exact", NULL};
    p_mpv_command_async(_mpv, REPLY_SEEK, args);
}

- (void)step:(NSInteger)frames
{
    const char *args[] = {frames < 0 ? "frame-back-step" : "frame-step", NULL};
    [self command:args];
}

- (float)volume { return (float)([self number:"volume"] / 100); }
- (void)setVolume:(float)v { [self setNumber:"volume" to:v * 100]; }
- (BOOL)muted { return [self flag:"mute"]; }
- (void)setMuted:(BOOL)m { [self setFlag:"mute" to:m]; }

@end

id<VKEngine> vk_engine_new(NSRect frame, NSString **why)
{
    NSString *problem = load_libmpv();
    if (problem) {
        *why = problem;
        return nil;
    }
    return [[VKMpvPlayer alloc] initWithFrame:frame problem:why];
}
