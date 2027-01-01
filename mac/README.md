# Tach for Mac

The Tach display in a window: core bars, GPU and memory, live, at any window size. The app
reads the data by itself, so it also works on a Mac with no Tach device. `tachd`, the daemon for the
device, is in `Daemon/` and uses the same samplers; see the [main README](../README.md).

```sh
make install   # build, and copy Tach.app to /Applications (quit Tach first)
make app       # build only
make daemon    # build tachd (launchd/install.sh installs it)
make test
```

You need Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).
The build signs with the team in `project.yml`.

## The window

The window has no title bar. Drag it at any point, and resize it at its edges. To close, minimize
or zoom it, use the **Window** menu.

**Window > Keep on Top** keeps the charts above the windows of other apps, on every Space and over
full-screen apps. The app keeps the setting after you quit.

## The Rex block

The app also has a block for the [Rex](https://www.superlogical.com/rex) terminal, which shows the
same data in a pane. It needs Rex server 1.1.0-preview.2 or later, and Tach in `/Applications`.
Install it one time:

```sh
ln -s /Applications/Tach.app/Contents/Resources/tach.lua ~/.config/rex/tach.lua
```

Then add this line to `~/.config/rex/init.lua`:

```lua
rex.plugin{ name = "tach", module = "tach" }
```

To open the block below the current pane:

```sh
rex block new --split=below com.peterichardson.tach.meter
```

A new version of the app also updates the block, because the file is a link. The plugin API of Rex
is not documented yet, and it can change.

## Data on stdout

`/Applications/Tach.app/Contents/MacOS/Tach --stdout` opens no window. It writes two JSON lines each
second, and stops when the reader closes the pipe:

```json
{"cpu":12.3,"gpu":7.0,"mem":21.46,"mem_total":64.00,"cores":"003264","super":"010000"}
```

`cpu` and `gpu` are percent, and `mem` is the peak of the interval in GB. `cores` (percent) and
`super` (01 for a super core) have one hex byte for each core, in kernel order. An unknown value has
no key.

## Data

| Row | Source |
|---|---|
| CPU | Mach ticks of each core (`host_processor_info`), 30 times each second |
| GPU | Residency of the `GPUPH` states from IOReport, 10 times each second. This is the `gpu_active_ratio` of `macmon`. |
| MEM | `host_statistics64`: app + wired + compressed, as "Memory Used" in Activity Monitor |

IOReport is a private library of macOS. If a macOS version removes it, the GPU row shows `--`. The
App Store does not accept apps that use it.

The layout, colours, bars, peak markers and the compressed time axis of the memory row are those
of the device (`../device/src`). The GPU curve travels at the same speed for its size, so a wider
window shows more time.
