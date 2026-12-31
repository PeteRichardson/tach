# Tach for Mac

The Tach display in a window: core bars, GPU and memory, live, at any window size. It has no
Python service and does not need `macmon`. The app reads the same sources by itself, so it also
works on a Mac with no Tach device.

```sh
make install   # build, and copy Tach.app to /Applications (quit Tach first)
make app       # build only
make test
```

You need Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).
The build signs with the team in `project.yml`.

## The window

The window has no title bar. Drag it at any point, and resize it at its edges. To close, minimize
or zoom it, use the **Window** menu.

**Window > Keep on Top** keeps the charts above the windows of other apps, on every Space and over
full-screen apps. The app keeps the setting after you quit.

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
