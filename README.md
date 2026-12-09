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

The app listens passively on a user-private Unix socket at `~/Library/Application Support/APC64Overlay/runtime/control.sock` while running. The executable also provides a real client, so scripts do not need to assemble `nc` pipelines:

```sh
apc64-overlay highlight pad:3,6 "Add the snare"
apc64-overlay highlight play "Start playback"
apc64-overlay target
apc64-overlay status
apc64-overlay clear
apc64-overlay activity
apc64-overlay feedback need-help
```

Invalid IDs and malformed commands return explicit `error:` responses. `status` includes the highlighted target, current user feedback, APC64 source/connection counts, and recent source-attributed activity. A new highlight resets feedback to `Waiting for your response`. Control IDs include `pad:1,1` through `pad:8,8`, `play`, `stop`, `record`, `session`, `note`, `chord`, `step-seq`, `project`, `custom`, `track:1` through `track:8`, and `none`. Highlighting is assistant intent only. CoreMIDI activity is separately shown as decoded Note On/Off, CC, or other messages; it is not presented as proof of a physical press or a lit pad.

## Hardware facts

Verified from the user's setup: macOS enumerated APC64 DAW, Notes, MIDI, and Custom sources; an observed Step Seq playback produced MIDI note 60 on channel 1; note-mode bottom-left pad triggered kick with root C and base octave +3.

Unknown and intentionally not inferred: the complete button/transport message map, which source corresponds to each physical control in every mode, readable LED patterns, saved-step state, and whether a live event came from a physical press, playback, or another host. This app observes all incoming packet statuses/data without filtering to Note On and never writes to the device.

## References

- [APC64 User Guide, official PDF, page 5](https://cdn.inmusicbrands.com/akai/APC64/APC64%20-%20User%20Guide%20-%20v1.1.pdf#page=5) — front-panel geometry; Step Sequencer pp. 30–38; editor/custom mode pp. 50–60.
- [apc64-control protocol, sections 4–8](https://github.com/esazhin/apc64-control/blob/main/PROTOCOL-SPEC.md#4-led-control) — host-written Session LEDs versus device-owned Step/Note/Custom LEDs and stored Custom colors; not a passive live LED readback.
- [apc64-control](https://github.com/esazhin/apc64-control) — useful public DAW-mode reference; Linux/browser-oriented and not a drop-in openDAW integration.

No manual, personal logs, screenshots, serials, or machine-specific paths are stored in this repository.

The full face uses neutral pad cells because passive Step Sequencer/Note LED state is not documented as readable. A yellow outline and arrow are assistant guidance, not hardware state. MIDI activity is source-attributed observation only; a known kick note does not prove a physical press.
