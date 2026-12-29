CFLAGS ?= -O2
# One architecture per file: Double Commander does not accept universal ones as plugins.
ARCH ?= $(shell uname -m)
override CFLAGS += -fobjc-arc -Wall -Wextra -Wno-unused-parameter -fvisibility=hidden -arch $(ARCH) -mmacosx-version-min=10.14
# Only libmpv's headers: the library is loaded when the plugin runs.
MPV_CFLAGS ?= $(shell pkg-config --cflags-only-I mpv 2>/dev/null || echo -I/opt/homebrew/include -I/usr/local/include)
FRAMEWORKS := -framework Cocoa -framework AVKit -framework AVFoundation -framework CoreMedia -framework QuartzCore
B := build
SHARED := src/vk.m src/vk.h src/vkstate.h

all: $(B)/videokeys.wlx $(B)/videokeys-mpv.wlx

$(B)/videokeys.wlx: $(SHARED) src/engine_av.m
	@mkdir -p $(B)
	$(CC) $(CFLAGS) -dynamiclib -o $@ src/vk.m src/engine_av.m $(FRAMEWORKS)

$(B)/videokeys-mpv.wlx: $(SHARED) src/engine_mpv.m
	@mkdir -p $(B)
	$(CC) $(CFLAGS) -DVK_MPV $(MPV_CFLAGS) -dynamiclib -o $@ src/vk.m src/engine_mpv.m \
		-framework Cocoa -framework OpenGL -framework QuartzCore

$(B)/test_plugin: tests/test_plugin.m src/vkstate.h
	@mkdir -p $(B)
	$(CC) $(CFLAGS) -o $@ $< $(FRAMEWORKS) -framework CoreVideo

# The mpv one needs mpv (brew install mpv), and ffmpeg for its AVI test.
test: all $(B)/test_plugin
	$(B)/test_plugin $(B)/videokeys.wlx
	$(B)/test_plugin $(B)/videokeys-mpv.wlx

clean:
	rm -rf $(B)

.PHONY: all test clean
