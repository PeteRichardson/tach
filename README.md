# Tach

Tach is a small external display that shows live CPU, GPU and memory use of a
Mac. It is a Raspberry Pi Pico 2 with an RA8875 driver board and a 4.3"
480×272 TFT, on one USB cable. The firmware is Rust. The main use is to
monitor the Mac while it runs local LLMs.

![The Tach display on the RA8875 panel: the CPU row shows one LED bar for each core with a peak marker above it, and the GPU and memory rows show live charts](images/tach-ra8875.jpg)

Each row has a big number and a graph. The display draws 30 frames each
second, and the charts travel smoothly at 12 pixels each second:

- The CPU row shows one bar for each core. Each bar is a stack of LED
  segments, lit up to the core's level, with a peak marker that holds the
  highest recent value and then falls. The number is the mean of all cores.
- The GPU chart shows the last 32 seconds. Its number is the mean of the last
  second.
- The MEM chart shows the last 5 minutes on a compressed time axis. Its right
  edge travels at the same speed as the other charts. Its scale zooms to the
  data, and the limits show at the left of the chart. Memory is "Memory Used",
  the same value as in Activity Monitor.
- A row that gets no new data for 5 seconds shows "--".

The design is in [docs/device-v2.md](docs/device-v2.md), with the decisions in
[docs/adr/](docs/adr/) and the terms in [GLOSSARY.md](GLOSSARY.md).

The first version ran in CircuitPython on an Adafruit PyPortal. It is retired:
its code and design notes are no longer in this repository. The reasons for the
replacement are in
[docs/adr/0001-rp2350-and-rust-for-the-device-firmware.md](docs/adr/0001-rp2350-and-rust-for-the-device-firmware.md).

## Files

| Path | Where it runs | What it does |
|---|---|---|
| `device/` | Pico 2 | Rust firmware. Asks the Mac for one sample each frame and draws the display. |
| `mac/Daemon/` | Mac | `tachd`, a small Swift daemon. Reads CPU, GPU and memory data, and answers each request from the device. |
| `mac/App/` | Mac | [Tach.app](mac/README.md): the same display in a window. It does not need the device. |
| `launchd/` | Mac | Builds and installs `tachd`, and starts it when you log in. |
| `fonts/` | Mac (build) | The fonts, as BDF files. The firmware build bakes them into the image. |

## Hardware

| Part | Notes |
|---|---|
| Raspberry Pi Pico 2 (RP2350) | Not the Pico 2 W. |
| Adafruit RA8875 driver board (PID 1590) | Rev E. |
| 4.3" 480×272 40-pin TFT | On the driver board's FPC connector. |
| 10 kΩ resistor | Pull-up on CS. |
| Raspberry Pi Debug Probe | To flash the firmware and read its log. |

The wiring, the checks before power and the SPI limits are in
[device/WIRING.md](device/WIRING.md).

## Requirements

- A Mac with Apple Silicon and macOS 15 or later. On an Intel Mac the GPU row
  shows "--".
- The Xcode command line tools: `xcode-select --install`.
- To flash the device: `probe-rs`, from [Homebrew](https://brew.sh).
- [rustup](https://rustup.rs). Do not also install Homebrew's `rust`: its
  `cargo` hides rustup's and has no embedded targets.

## Set up the Mac

```sh
git clone https://github.com/PeteRichardson/tach.git
cd tach
launchd/install.sh
```

This builds `tachd`, copies it to `~/Library/Application Support/Tach`, and
starts it now and at each login. It does not need `sudo`.

`tachd` waits until macOS reports a USB device with the product name "tach
device". It then connects, and takes samples only while the device is
connected. Without a device it does no work.

```sh
launchd/install.sh             # build, install (or reinstall) and start
launchd/install.sh status      # show whether the agent runs
launchd/install.sh uninstall   # stop and remove the agent and tachd
```

Run `install.sh` again after you change the code. The log is in
`~/Library/Logs/tachd.log`.

## Flash the device

Connect the debug probe to the Pico 2 (SWDIO GP20, SWCLK GP21, GND), and
connect the Pico 2 USB port to the Mac. Then:

```sh
brew install probe-rs-tools
cd device
cargo run --release
```

`device/rust-toolchain.toml` makes rustup install the RP2350 target the first
time. `cargo run` flashes the image with `probe-rs` and then shows the device
log. The log line `fps ...` gives the frame rate and the draw time each second.
Push Ctrl-C to stop the log. The device continues to run.

## Development

Run these for every change:

```sh
cargo test --manifest-path device/host-tests/Cargo.toml   # firmware tests, on the Mac
make -C mac test                                          # tachd and Tach.app tests
```

The Mac tests need Xcode and XcodeGen (`brew install xcodegen`).

To run a new `tachd` by hand, stop the agent first, because only one program
can use the device:

```sh
launchd/install.sh uninstall
make -C mac daemon && mac/build/tachd      # Ctrl-C stops it
```

Run the firmware tests from the repository root, so that
`device/.cargo/config.toml` does not force the RP2350 target. The tests need
no device attached.

GitHub Actions runs both on every pull request and on every merge to
`main` (`.github/workflows/ci.yml`).

The bring-up log, with the measurements and the problems found on the
hardware, is in [device/BRINGUP.md](device/BRINGUP.md).
`cargo run --release --bin ra8875_bringup` runs a test of each wire and of
the SPI link.

## Troubleshooting

| Problem | What to do |
|---|---|
| A row shows "--". | That row got no new data for 5 seconds. If only GPU shows "--", macOS gives no GPU data (IOReport). If all rows do, make sure that `tachd` runs: `launchd/install.sh status`. |
| The charts are blank. | The device got no reply from the Mac for 5 seconds. Make sure that `tachd` runs, and look in its log: another program can have the device port. |
| The panel stays dark. | Look at the FPC ribbon direction in [device/WIRING.md](device/WIRING.md), "Checks before power". |
| Random shapes on the panel. | SPI writes are lost. Look at the SPI settings in [device/WIRING.md](device/WIRING.md). |
| The MEM chart does not show the full size of a model. | The LLM runtime maps the model file into memory (mmap). macOS counts those file-backed pages in `external_page_count`, and `tachd` follows Activity Monitor in excluding them from "Memory Used". See [docs/device-v2.md](docs/device-v2.md), "Mac-side sources". |

## License

MIT. See [LICENSE](LICENSE).
