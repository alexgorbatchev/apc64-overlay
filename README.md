# APC64 Overlay

Native macOS floating guide and passive MIDI observer for the Akai APC64. It stays above other windows, is draggable, and never sends MIDI or changes controller state.

## Quick reference

| Section | Use |
|---|---|
| [Run](#run) | Build and launch the overlay |
| [Control socket](#control-socket) | Script a highlight or read feedback |
| [Hardware facts](#hardware-facts) | What is known versus deliberately unknown |
| [References](#references) | Official geometry and mode documentation |

## Run

```sh
just setup
just run
```

The required independent recipes are `just setup` and `just run`; `just test` and `just check` cover meaningful behavior.

## Control socket

The app listens passively on `/tmp/apc64-overlay.sock` while running. Use `nc -U` or any Unix-socket client:

```sh
printf 'highlight pad:3,6 Add the snare\n' | nc -U /tmp/apc64-overlay.sock
printf 'highlight play Start playback\n' | nc -U /tmp/apc64-overlay.sock
printf 'target\n' | nc -U /tmp/apc64-overlay.sock
printf 'clear\n' | nc -U /tmp/apc64-overlay.sock
printf 'activity\n' | nc -U /tmp/apc64-overlay.sock
printf 'feedback need-help\n' | nc -U /tmp/apc64-overlay.sock
```

Control IDs include `pad:1,1` through `pad:8,8`, `play`, `stop`, `step-seq`, `note`, `device`, `custom`, and `none`. Highlighting is assistant intent only. CoreMIDI activity is separately shown as decoded status/data; it is not presented as proof of a physical press or a lit pad.

## Hardware facts

Verified from the user's setup: macOS enumerated APC64 DAW, Notes, MIDI, and Custom sources; an observed Step Seq playback produced MIDI note 60 on channel 1; note-mode bottom-left pad triggered kick with root C and base octave +3.

Unknown and intentionally not inferred: the complete button/transport message map, which source corresponds to each physical control in every mode, readable LED patterns, saved-step state, and whether a live event came from a physical press, playback, or another host. This app observes all incoming packet statuses/data without filtering to Note On and never writes to the device.

## References

- [APC64 User Guide, official PDF](https://cdn.inmusicbrands.com/akai/APC64/APC64%20-%20User%20Guide%20-%20v1.1.pdf) — front panel geometry p. 5; Step Sequencer pp. 30–38; editor/custom mode pp. 50–60.
- [apc64-control](https://github.com/esazhin/apc64-control) — useful public DAW-mode reference; Linux/browser-oriented and not a drop-in openDAW integration.

No manual, personal logs, screenshots, serials, or machine-specific paths are stored in this repository.
