# Video Keys

Double Commander viewer plugins (WLX) for **macOS** which play videos and can be controlled
with the keyboard. The preview built into Double Commander needs the mouse.

| Plugin | Plays | Needs |
| --- | --- | --- |
| `videokeys.wlx` | what macOS itself can play in `.mp4`, `.m4v` and `.mov` files | nothing |
| `videokeys-mpv.wlx` | what [mpv](https://mpv.io) plays in `.avi`, `.mkv`, `.webm`, `.wmv`, `.asf`, `.flv`, `.mpg`, `.mpeg`, `.vob`, `.ts`, `.mts`, `.m2ts`, `.ogv`, `.3gp`, `.divx`, `.rm` and `.rmvb` files, such as DivX and Xvid | `brew install mpv` |

Both have the same keys, and both read a video as it plays: on a network share they do not
copy the file first. The mpv one reads at most 32 MiB ahead. It has no buttons or bar for
the mouse, only the keys.

| Key | Action |
| --- | --- |
| `Space` | Play or pause |
| `←` `→` | Skip 5 seconds |
| `Shift+←` `Shift+→` | Skip 30 seconds |
| `0` ... `9` | Go to 0%, 10%, ... 90% |
| `Home` (`Fn+←`) | Back to the start |
| `↑` `↓` | Volume |
| `M` | Mute |
| `,` `.` | One frame back or forward |
| `[` `]` | Slower or faster |

In the viewer (`F3`) the keys work at once. Double Commander's own shortcuts still work, for
example `N` and `P` for the next and previous file, and `Esc` to close. The exception is
`1` ... `9`, which otherwise switch between text, hex and so on: use its menu for that.

In the quick view panel (`Ctrl+Q`) the keys belong to the file list, until you press
**`Ctrl+Shift+Q`** or click the video. A colored frame shows that the video has them.
`Esc`, `Ctrl+Shift+Q` or a click elsewhere gives them back.

## Install

For Apple silicon, in Terminal:

    mkdir -p ~/Library/Application\ Support/doublecmd-plugins
    cd ~/Library/Application\ Support/doublecmd-plugins
    curl -fLO https://github.com/lknop/doublecmd-videokeys/releases/latest/download/videokeys.wlx
    curl -fLO https://github.com/lknop/doublecmd-videokeys/releases/latest/download/videokeys-mpv.wlx

The second one is only for the other formats; it also needs mpv: `brew install mpv`.

If you download it with a browser from the
[latest release](https://github.com/lknop/doublecmd-videokeys/releases/latest) instead, macOS has to be told
to trust it, because it is not notarized:

    xattr -d com.apple.quarantine videokeys.wlx videokeys-mpv.wlx

On an Intel Mac, or if you prefer, build them with the Xcode command line tools
(`xcode-select --install`). The mpv one needs mpv's headers: `brew install mpv`.

    make
    mkdir -p ~/Library/Application\ Support/doublecmd-plugins
    cp build/videokeys.wlx build/videokeys-mpv.wlx ~/Library/Application\ Support/doublecmd-plugins/

In Double Commander: *Configuration > Options > Plugins > Viewer plugins > Add*, choose the file;
the same for the second one. Then **drag their rows above `MacPreview`**: the first plugin
which accepts a file shows it, and `MacPreview` accepts videos too. Between the two the order
does not matter, they take different files.

## Good to know

- Volume and mute are remembered until Double Commander quits.
- Up to macOS 12 the play button always starts at normal speed. `Space` keeps the chosen one.
- The keys cannot be changed.
- The mpv one uses mpv from Homebrew (`/opt/homebrew` or `/usr/local`) or MacPorts, but not
  its settings (`mpv.conf`). Without mpv it says so instead of playing.

## Development

`src/vk.m` (the keys, the view and the plugin interface) is the same in both plugins. The
player is in `src/engine_av.m` (AVFoundation) or `src/engine_mpv.m` (libmpv, loaded when the
plugin runs).

`make test` generates a video, loads each plugin into a small test application and presses the
keys; the mpv one also plays an Xvid AVI if ffmpeg is there. It needs a Mac with a graphical
session and mpv. `build/test_plugin A.wlx B.wlx` tests A with B loaded first, as when both are
in Double Commander. Pushing a tag such as `v0.1.0` makes a release.

## License

[MIT](LICENSE)
