# Video Keys

A Double Commander viewer plugin (WLX) for **macOS** which plays videos and can be controlled
with the keyboard. The preview built into Double Commander needs the mouse.

Plays what macOS itself can play in `.mp4`, `.m4v` and `.mov` files.

| Key | Action |
| --- | --- |
| `Space` | Play or pause |
| `←` `→` | Skip 5 seconds |
| `Shift+←` `Shift+→` | Skip 30 seconds |
| `Home` | Back to the start |
| `↑` `↓` | Volume |
| `M` | Mute |
| `,` `.` | One frame back or forward |
| `[` `]` | Slower or faster |

In the viewer (`F3`) the keys work at once. Double Commander's own shortcuts still work, for
example `N` and `P` for the next and previous file, and `Esc` to close.

In the quick view panel (`Ctrl+Q`) the keys belong to the file list, until you press
**`Ctrl+Shift+Q`** or click the video. A colored frame shows that the video has them.
`Esc`, `Ctrl+Shift+Q` or a click elsewhere gives them back.

## Install

In Terminal:

    mkdir -p ~/Library/Application\ Support/doublecmd-plugins
    curl -fL -o ~/Library/Application\ Support/doublecmd-plugins/videokeys.wlx \
      https://github.com/lknop/doublecmd-videokeys/releases/latest/download/videokeys-$(uname -m).wlx

This gets the file for your Mac: `arm64` for Apple silicon, `x86_64` for Intel. If you run the
Intel version of Double Commander on Apple silicon, use `x86_64` there too, instead of `$(uname -m)`.

If you download it with a browser from the
[latest release](https://github.com/lknop/doublecmd-videokeys/releases/latest) instead, macOS has to be told
to trust it, because it is not notarized:

    xattr -d com.apple.quarantine videokeys-*.wlx

Or build it, with the Xcode command line tools (`xcode-select --install`):

    make
    mkdir -p ~/Library/Application\ Support/doublecmd-plugins
    cp build/videokeys.wlx ~/Library/Application\ Support/doublecmd-plugins/

In Double Commander: *Configuration > Options > Plugins > Viewer plugins > Add*, choose the file.
Then **drag its row above `MacPreview`**: the first plugin which accepts a file shows it, and
`MacPreview` accepts videos too.

## Good to know

- Volume and mute are remembered until Double Commander quits.
- Up to macOS 12 the play button always starts at normal speed. `Space` keeps the chosen one.
- The keys cannot be changed.

## Development

`make test` generates a video, loads the plugin into a small test application and presses the
keys. It needs a Mac with a graphical session. Pushing a tag such as `v0.1.0` makes a release.

## License

[MIT](LICENSE)
