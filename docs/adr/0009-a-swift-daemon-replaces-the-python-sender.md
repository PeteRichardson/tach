# A Swift daemon replaces the Python sender

`tachd`, a small Swift daemon in `mac/Daemon`, replaces `tach-sender.py`, its virtual environment
and the `macmon` subprocess. It reads the GPU from IOReport in its own process, with the sampler of
Tach.app. This replaces the GPU part of ADR-0007. CPU from Mach ticks does not change.

- IOKit tells `tachd` when a serial port of a Tach device appears or goes away. There is no poll,
  and no sample without a device.
- To open the port sets DTR, and the firmware pulls only when DTR is set. This is the handshake.
  The wire does not change (ADR-0006), so the firmware does not change.
- The launchd label stays `com.peterichardson.tach-sender`, so an install replaces the old agent.
- PyPortal (v1) support is gone. `Tach --stdout` replaces `tach-sender.py --stdout`.

## Why

ADR-0007 kept `macmon` so that this project did not own the fragile IOReport code. Tach.app then
needed that code, so the project owns it now, and a second source for the same number has no value.
Without Python there is no environment to install or repair, and no child process to restart.

Measured on the M5 Ultra on 2027-01-01, with the device connected:

| | Memory (RSS) | CPU |
| --- | --- | --- |
| `tach-sender.py` and `macmon` | 163 MB + 21 MB | 1.0 % + 8.6 % |
| `tachd` | 10–13 MB | 2.4 % |

`tachd` takes 0.7 ms on average to answer a pull, and 2.6 ms at most, in a frame of 33 ms. Under a
GPU load the sampler and `macmon` agreed: 21.6–23.6 % and 22.9–23.7 % in windows of 1 s.

Python can also call IOReport, through `ctypes`. That removes `macmon`, but keeps Python.

## Consequences

- IOReport is private. If a macOS version changes it, the GPU row shows `--`, or `tachd` can crash.
  One correction in `mac/Shared/Samplers.swift` repairs the daemon and the app.
- The install builds from source, so it needs the Xcode command line tools.
- `fonts/make-fonts.py` is the only Python file. It runs only when the font changes, and `uv run`
  gets its dependency.
