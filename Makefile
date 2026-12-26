CFLAGS ?= -O2
# Both architectures: Double Commander may run natively or under Rosetta.
ARCH ?= -arch arm64 -arch x86_64
override CFLAGS += -fobjc-arc -Wall -Wextra -Wno-unused-parameter -fvisibility=hidden $(ARCH) -mmacosx-version-min=10.14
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
