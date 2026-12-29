/* The player of Video Keys: AVFoundation, for what macOS itself can play. */
#import <AVKit/AVKit.h>
#import <AVFoundation/AVFoundation.h>
#import "vk.h"

const char *const vk_detect_string = "EXT=\"MP4\" | EXT=\"M4V\" | EXT=\"MOV\"";

@interface VKPlayerView : AVPlayerView
@end

@implementation VKPlayerView
- (BOOL)acceptsFirstResponder { return NO; }
@end

@interface VKAVPlayer : NSObject <VKEngine>
- (instancetype)initWithFrame:(NSRect)frame;
@end

@implementation VKAVPlayer {
    AVPlayer *_player;
    VKPlayerView *_view;
    BOOL _closed;
}
@synthesize onError = _onError;

- (instancetype)initWithFrame:(NSRect)frame
{
    if (!(self = [super init]))
        return nil;
    _player = [AVPlayer new];
    [_player addObserver:self forKeyPath:@"currentItem.status" options:0 context:NULL];
    _view = [[VKPlayerView alloc] initWithFrame:frame];
    _view.controlsStyle = AVPlayerViewControlsStyleInline;
    _view.player = _player;
    return self;
}

- (NSView *)view { return _view; }

- (void)load:(NSString *)path
{
    AVPlayerItem *item = [AVPlayerItem playerItemWithURL:[NSURL fileURLWithPath:path]];
    item.audioTimePitchAlgorithm = AVAudioTimePitchAlgorithmTimeDomain; /* same pitch at any speed */
    [_player replaceCurrentItemWithPlayerItem:item];
}

- (void)close
{
    if (_closed)
        return;
    _closed = YES;
    [_player removeObserver:self forKeyPath:@"currentItem.status"];
    [_player pause];
    [_player replaceCurrentItemWithPlayerItem:nil];
    _view.player = nil;
}

- (void)observeValueForKeyPath:(NSString *)path ofObject:(id)object
                        change:(NSDictionary *)change context:(void *)context
{
    dispatch_async(dispatch_get_main_queue(), ^{
        AVPlayerItem *item = self->_player.currentItem;
        if (item.status == AVPlayerItemStatusFailed && self->_onError)
            self->_onError(item.error.localizedDescription ?: @"unknown error");
    });
}

- (BOOL)ready { return _player.currentItem.status == AVPlayerItemStatusReadyToPlay; }
- (BOOL)failed { return _player.currentItem.status == AVPlayerItemStatusFailed; }

- (double)duration
{
    CMTime d = _player.currentItem.duration;
    return CMTIME_IS_NUMERIC(d) ? CMTimeGetSeconds(d) : 0;
}

- (double)position
{
    CMTime t = _player.currentTime;
    return CMTIME_IS_NUMERIC(t) ? CMTimeGetSeconds(t) : 0;
}

- (BOOL)playing { return _player.rate != 0; }

- (BOOL)atEnd
{
    double end = self.duration;
    return end > 0 && self.position >= end - 0.05;
}

- (void)playAtSpeed:(float)speed
{
    if (@available(macOS 13.0, *))
        _player.defaultRate = speed; /* for the button */
    _player.rate = speed;
}

- (void)pause { [_player pause]; }

- (void)setSpeed:(float)speed
{
    if (@available(macOS 13.0, *))
        _player.defaultRate = speed;
    if (_player.rate != 0)
        _player.rate = speed;
}

- (void)seekTo:(double)seconds done:(void (^)(void))done
{
    AVPlayerItem *item = _player.currentItem;
    [_player seekToTime:CMTimeMakeWithSeconds(seconds, 60000)
          toleranceBefore:kCMTimeZero
           toleranceAfter:kCMTimeZero
        completionHandler:^(BOOL finished) {
          dispatch_async(dispatch_get_main_queue(), ^{
              if (self->_player.currentItem == item)
                  done();
          });
        }];
}

- (void)step:(NSInteger)frames
{
    [_player pause];
    [_player.currentItem stepByCount:frames];
}

- (float)volume { return _player.volume; }
- (void)setVolume:(float)v { _player.volume = v; }
- (BOOL)muted { return _player.muted; }
- (void)setMuted:(BOOL)m { _player.muted = m; }

@end

id<VKEngine> vk_engine_new(NSRect frame, NSString **why)
{
    (void)why;
    return [[VKAVPlayer alloc] initWithFrame:frame];
}
