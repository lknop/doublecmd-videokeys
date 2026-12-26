CFLAGS ?= -O2
# One architecture per file: Double Commander does not accept universal ones as plugins.
ARCH ?= $(shell uname -m)
override CFLAGS += -fobjc-arc -Wall -Wextra -Wno-unused-parameter -fvisibility=hidden -arch $(ARCH) -mmacosx-version-min=10.14
FRAMEWORKS := -framework Cocoa -framework AVKit -framework AVFoundation -framework CoreMedia -framework QuartzCore
B := build

all: $(B)/videokeys.wlx

$(B)/videokeys.wlx: src/videokeys.m
	@mkdir -p $(B)
	$(CC) $(CFLAGS) -dynamiclib -o $@ $< $(FRAMEWORKS)

$(B)/test_plugin: tests/test_plugin.m
	@mkdir -p $(B)
	$(CC) $(CFLAGS) -o $@ $< $(FRAMEWORKS) -framework CoreVideo

test: $(B)/videokeys.wlx $(B)/test_plugin
	$(B)/test_plugin $(B)/videokeys.wlx

clean:
	rm -rf $(B)

.PHONY: all test clean
