# APC64 Overlay

Native macOS floating visual HUD and CoreMIDI/SysEx proxy for the Akai APC64 and the Novation Launchpad Pro [MK3], one device at a time. Designed for hands-free, voice-driven workflows alongside openDAW or standalone use—stays above other windows, is draggable and resizable, and exposes live controller telemetry and hardware control over a local Unix socket.

| Akai APC64 | Novation Launchpad Pro [MK3] |
|---|---|
| ![APC64 HUD: a Step Sequencer drill on its Hold Shift + Quantize step, with lit pads and a touch strip](docs/images/apc64-hud.png) | ![Launchpad Pro MK3 HUD: a Programmer-mode drill on a Hold Shift + pad step, with lit and pulsing pads](docs/images/launchpad-hud.png) |

Regenerate these with `just readme-images` after HUD changes.

## Quick reference

| Section | Use |
|---|---|
| [Run](#run) | Build and launch the HUD/proxy |
| [Control & proxy CLI](#control--proxy-cli) | Query device state/events or drive LEDs, OLED, modes, and SysEx |
| [Launchpad Pro MK3](#launchpad-pro-mk3) | Second device: modes, lighting, and what is still unverified |
| [Hardware capabilities & limits](#hardware-capabilities--limits) | Verified firmware 1.2.1.6 surface & SysEx boundaries |
| [References](#references) | Official geometry and protocol specifications |

## Run

```sh
just setup
just run
```

By default, the app claims APC64 DAW host mode when an APC64 connects (compatible with openDAW, which uses Web MIDI note/CC ports) and cleanly sends DAW-mode-off on quit, `SIGINT`, `SIGTERM`, or `release`. Pass `--passive` to launch in observe-only mode alongside Ableton Live or Bitwig:

```sh
.build/debug/apc64-overlay --passive
```

The HUD shows one device at a time: the only connected one, otherwise the last one chosen with `apc64-overlay device <apc64|launchpad>` (saved across restarts). Switching releases the previous device back to standalone use.

The required independent recipes are `just setup` and `just run`; `just test` and `just check` cover protocol, proxy, geometry, and build verification.

## Control & proxy CLI

While running, the app listens on a user-private Unix socket at `~/Library/Application Support/APC64Overlay/runtime/control.sock`. The executable is also the CLI client:

```sh
# Single-step HUD cues & incremental multi-step sequences (no JSON input)
apc64-overlay show pad:-3,4 --color green --text "Check pad (3rd from bottom, 4th from left)" --expect "Pad should be lit green"
apc64-overlay seq start "Step Seq Beat" --auto-advance
apc64-overlay seq add step-seq --text "Press Step Seq" --oled "STEP SEQ"
apc64-overlay seq add quantize --hold shift --text "Hold Shift + Quantize" --oled "RECORD QUANT"
apc64-overlay seq add pad:-3,4 --color green --expect "Pad should be lit green"
apc64-overlay seq replace 3 pad:-3,5 --color red --expect "Pad turns red"
apc64-overlay seq remove 3
apc64-overlay next
apc64-overlay prev
apc64-overlay step 2
apc64-overlay clear
apc64-overlay target
apc64-overlay state
apc64-overlay events                 # recent decoded events with monotonic seq
apc64-overlay events 42              # only events after seq 42
apc64-overlay watch                  # stream live decoded events as NDJSON
apc64-overlay watch --from 42 --count 5

# Note-view pad calibration & live chord recognition
apc64-overlay calibrate start        # interactive 2-tap calibration (bottom-left, top-right)
apc64-overlay calibrate set C2 F#5   # explicit grid bounds
apc64-overlay calibrate clear

# Screen pointer: arrows, rings and boxes over any app (e.g. openDAW in Chrome). Clicking any part
# of a marker hides it without stealing focus; everything else stays click-through.
apc64-overlay windows chrome         # window ids, bounds (points) and display scale
apc64-overlay point 640 360 --text "Kick preview"                 # global points, primary display top-left origin
apc64-overlay point 120 80 --window chrome --box 40x24 --text "Kick, beat 1"
apc64-overlay point 412 300 --window 4242 --px --box 36x28 --add   # pixels from `screencapture -o -l 4242`
apc64-overlay point clear            # `clear` also removes markers

# Official User Guide: downloaded once, checksum-verified, cached outside the repo.
# The viewer (also opened by the HUD's book button) flips with ←/→ or h/l, resizes with locked aspect,
# and remembers its place in $XDG_STATE_HOME/apc64-overlay/ui-state.json.
apc64-overlay manual fetch           # or: manual fetch --from <local copy of the PDF>
apc64-overlay manual search "send to usb"
apc64-overlay manual text 31
apc64-overlay manual image 30 --find "STEP SEQ"           # PNG path for agents to inspect
apc64-overlay manual show 30 --find "STEP SEQ" --text "Press STEP SEQ"
apc64-overlay manual hide

# APC64 hardware ownership & control (colors accept 0..127, named colors, or #RRGGBB)
apc64-overlay claim
apc64-overlay release
apc64-overlay mode step-seq          # session|overview|note|chord|drum|step-seq|project|custom
apc64-overlay oled 0 "STEP SEQ"
apc64-overlay oled-color cyan
apc64-overlay led pad:-3,4 green 6
apc64-overlay led pad:3,6 "#ff5400" 6
apc64-overlay led-clear
apc64-overlay strip-led 1 1 "#00ff00" 8192

# Guarded SysEx queries, backups & field-level edits (backup -> write -> read-back verify -> auto-rollback)
apc64-overlay identity               # firmware version & serial
apc64-overlay global                 # Global Settings (0x17)
apc64-overlay global-set led-level=75 sync=usb sync-out-usb=on
apc64-overlay project 0              # live edit buffer (0) or saved slots 1..24 (0x13)
apc64-overlay project-pad 0 pad:-1,1 --note C4 --color "#ff0000" --aftertouch on --channel 1
apc64-overlay project-strip 0 1 --cc 74 --bipolar on --color cyan
apc64-overlay backup                 # save Global + slot 0 binary backups under Application Support
apc64-overlay backup --all           # save Global + all slots 0..24
apc64-overlay write-global <56 raw hex bytes>
apc64-overlay write-project <0..24> <880 raw hex bytes>
apc64-overlay raw-midi <1..3 hex bytes>
apc64-overlay raw-sysex <F0 ... F7 hex bytes>
```

Invalid control IDs and malformed commands return explicit `error:` responses. `state` (and `status`) returns connected ports, ownership mode (`daw-host`, `passive`, `offline`), live pad mode, firmware/serial identity, held controls, live held MIDI notes with recognized chord (`currentChord`) and recent chord trail (`chordTrail`), Note-view calibration status, live touch-strip positions, OLED text cache, active HUD target, and recent decoded events. Control IDs cover all 128 hardware controls (`pad:1,1`–`pad:8,8` with negative indices `-1` to `-8` supported from the bottom or right, e.g. `pad:-3,4` resolves to `pad:6,4`, `session`, `note`, `chord`, `step-seq`, `project`, `custom`, `play`, `stop`, `record`, `scene:1`–`scene:8`, `strip:left:1`–`4`, `strip:right:1`–`4`, `track:1`–`8`, `track-control:1`–`8`, left-column function/mode buttons, `left`/`right`/`up`/`down`, `oled`, `encoder`, and `none`).

## Launchpad Pro MK3

The Launchpad is observe-only by default, so Note, Chord, Custom and Sequencer keep playing into the DAW: the overlay reads notes on `LPProMK3 MIDI` and the layout reports the device sends on every view change.

```sh
apc64-overlay device launchpad
apc64-overlay claim                  # DAW mode: Session view and DAW-port buttons belong to the overlay
apc64-overlay mode session           # needs DAW mode
apc64-overlay mode programmer        # full control of all 106 LEDs; pads stop playing musical layouts
apc64-overlay led pad:-1,1 red pulse # palette light: steady | flash | pulse
apc64-overlay rgb play "#ff8000"     # exact RGB (Programmer mode)
apc64-overlay mode live              # back to the device's own layouts
apc64-overlay release                # leave Programmer and DAW mode
```

Control IDs follow the APC64 conventions where they overlap (`pad:<row>,<col>` with row 1 at the top, `scene:1..8`, `track:1..8`, `track-control:1..8`, `shift`, `up`/`down`/`left`/`right`), plus `session`, `note`, `chord`, `custom`, `sequencer`, `projects`, `clear`, `duplicate`, `quantise`, `fixed-length`, `play`, `record`, `logo` and `setup` (no MIDI). The HUD mirrors app lights in Programmer mode and in host-drawn Session view; other layouts draw their own pads, which the device never reports.

The protocol follows Novation's Programmer's Reference. Not yet confirmed on hardware: macOS port names, which port accepts SysEx (setup messages go to both MIDI and DAW ports), the layout-report bytes, button CC values, Programmer-mode aftertouch, and palette RGB (sampled from Novation's swatch chart).

## Hardware capabilities & limits

- **Full DAW-port telemetry & output (firmware 1.2.1.6):** In DAW host mode, the proxy receives live pad-mode reports (`0x19`), physical button/transport/track/scene/shift/encoder presses, 14-bit touch-strip positions, and played notes/velocity/poly-aftertouch across all 4 USB MIDI ports (`DAW`, `Notes`, `MIDI`, `Custom`). It can drive Session/button/strip LEDs with the exact 128-entry APC64/Ableton RGB palette (by index, name, or nearest `#RRGGBB`), OLED text/backlight, programmatic mode switches, Global Settings (`0x17`/`0x18`), and Project slots 0–24 (`0x13`/`0x14`).
- **Guarded SysEx persistence:** High-level `global-set`, `project-pad`, and `project-strip` commands read the live block first, persist a timestamped raw backup under `~/Library/Application Support/APC64Overlay/backups/`, patch only the requested fields while preserving unknown/reserved bytes, verify the read-back byte-for-byte, and automatically restore the original block on mismatch or timeout.
- **openDAW compatibility & Note-view calibration:** In Note, Chord, Step Seq, and Custom modes, pad notes, velocities, aftertouch, and custom CCs continue flowing to `APC64 Notes` / `APC64 Custom` for openDAW while the proxy retains DAW-port telemetry and control. Running `calibrate start` (two corner taps) maps incoming `Notes`-port MIDI back onto physical pads on the HUD in Note view, alongside live chord detection.
- **HUD mirror of device lights:** the HUD shows only lights it knows the device displays. In Session view these are the LEDs the app lit, repainted whenever the device returns to Session (it wipes host LEDs on every view change). In Custom view they are the loaded project's rest and pressed colours from slot 0, with presses mapped exactly by note and channel. Note, Chord and Step Seq pads are device-drawn and never reported, so they are not mirrored. Palette colours approximate the hardware; lit state, brightness, pulse and blink are exact.
- **Firmware limits:** Step Sequencer patterns/saved steps, Note/Chord scale/root/octave settings, and device-owned pad LEDs outside Session view are not exposed over any documented MIDI or SysEx block on the APC64.

## References

- [APC64 User Guide, official PDF, page 5](https://cdn.inmusicbrands.com/akai/APC64/APC64%20-%20User%20Guide%20-%20v1.1.pdf#page=5) — front-panel geometry; Step Sequencer pp. 30–38; editor/custom mode pp. 50–60.
- [Launchpad Pro [MK3] Programmer's Reference](https://fael-downloads-prod.focusrite.com/customer/prod/s3fs-public/downloads/LPP3_prog_ref_guide_200415.pdf) — modes, layouts, control indices, LED messages; [User Guide](https://fael-downloads-prod.focusrite.com/customer/prod/s3fs-public/downloads/Launchpad%20Pro%20User%20Guide.pdf) p11 for the top view.
- [apc64-control protocol specification](https://github.com/esazhin/apc64-control/blob/main/PROTOCOL-SPEC.md) — DAW-mode handshake, surface mappings, LED/OLED control, and 7-bit packed Project/Global SysEx layouts.

No manual PDF, personal logs, desktop or device screenshots, serials, or machine-specific paths are stored in this repository; the HUD images above are rendered from simulated state.
