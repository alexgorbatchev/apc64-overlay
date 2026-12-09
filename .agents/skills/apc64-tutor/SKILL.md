---
name: apc64-tutor
description: Use when tutoring, coaching, or guiding a user hands-free on an Akai APC64 with apc64-overlay, including setting up visual HUD cues or multi-step sequences, pointing at on-screen DAW or app controls such as openDAW in a browser, inspecting live controller state or chords, streaming MIDI events, calibrating Note-mode pads, driving hardware LEDs, OLED, or modes, or performing guarded SysEx edits.
author: alexgorbatchev
metadata:
  created_on: 2026-12-09 11:23
  last_modified: 2026-12-09 11:42
  status: current
---

Load [CLI contract and state schema](references/cli-and-state.md) before constructing non-pad control IDs, parsing `state` JSON fields, setting LED animation channels or strip modes, resolving a `point` coordinate error, or running `global-set`, `project-pad`, or `project-strip`. Run `apc64-overlay --help` for full subcommand syntax.

## Session startup and DAW ownership

1. Check whether the HUD/proxy is running with `apc64-overlay state`. Exit code `2` with `error: overlay is not running` means the app is not launched; start it with `just run` (or `.build/debug/apc64-overlay`).
2. Match ownership to the user's host before sending any hardware output:
   - **openDAW or standalone:** keep default `daw-host` mode (`claim`). Notes, velocity, poly aftertouch, and custom CCs continue flowing to `APC64 Notes` and `APC64 Custom` while the proxy receives DAW-port presses, mode reports, and touch strips and can drive OLED and Session LEDs.
   - **Ableton Live or Bitwig:** launch with `--passive` or run `apc64-overlay release`. Do not run `claim`, `mode`, `led`, `led-clear`, `oled`, `oled-color`, or `strip-led` while another DAW owns the `DAW` port.
3. If `connected` is `false` in `state`, tell the user no APC64 USB MIDI ports are visible and continue only HUD-only instruction until hardware appears.

## Hands-free voice tutoring loop

The user's hands stay on the APC64 and communication is over voice. The HUD has no interactive confirmation buttons (only Quit); never instruct the user to click anything in the HUD.

- **Single cues:** use `apc64-overlay show <ctrl...> [--hold <ctrl>] [--color <c>] [--oled <t>] [--text <t>] [--expect <t>]`.
- **Multi-step drills:** build incrementally so an error on step N never discards earlier steps:
  1. `apc64-overlay seq start "<title>" [--auto-advance]`
  2. `apc64-overlay seq add <ctrl...> [flags]` for each step. If a step returns `error:`, fix that command and retry; prior steps stay intact.
  3. Adjust live sequences in place with `seq replace <1..N> ...` or `seq remove <1..N>` instead of rebuilding from scratch.
- **Spatial pad addressing:** prefer negative pad indices for bottom-up or right-to-left cues (`pad:-1,1` = bottom-left, `pad:-3,4` = 3rd row from bottom, 4th column from left, `pad:-1,-1` = bottom-right) rather than converting manually from top-left (`pad:1,1`).
- **Mirror expected physical feedback:** include `--color`, `--oled`, and `--expect` whenever the hardware should display a specific LED color or OLED readout.
- **Auto-advance discipline:** pass `--auto-advance` only when every step in the sequence is observable over MIDI (`DAW`-port buttons, mode changes, touch strips, encoder, or calibrated Note pads). When any step cannot be observed over MIDI, omit `--auto-advance` and advance verbally with `next`, `prev`, or `step <1..N>`.
- **Cleanup:** run `apc64-overlay clear` (and `led-clear` if you lit Session LEDs) when finishing a drill so stale cues do not linger on screen. `clear` also removes screen markers.

## Pointing at on-screen software

Never describe a software control's location in prose ("the white key labeled C3, trace right until...") when you can point at it. `point` draws arrows, rings, and boxes above every app, including full-screen ones, and needs no Accessibility or Screen Recording permission.

1. Find the window with `apc64-overlay windows <app>` (for example `windows chrome`). It returns window `id`, `bounds` in points, and display `scale`.
2. Locate the control: capture that window (for example `screencapture -o -l <id> out.png`) and measure the target in the screenshot's pixels.
3. Point with window-relative screenshot pixels so no conversion is needed: `apc64-overlay point <x> <y> --window <id> --px [--box <W>x<H>] --text "<instruction>"`. Use `--box` for cells, keys, and buttons (x,y is the box's top-left corner) and a bare point for small icons. Without `--px`, coordinates are points; without `--window`, they are global points whose origin is the primary display's top-left (other displays can be negative).
4. For several targets, such as each step of a beat, add markers with `--add`. They are numbered, so refer to them by number aloud ("double-click where 2 points"). The layout keeps labels apart and stops arrows from crossing, even for adjacent grid cells.
5. Remove markers with `point clear` once the user acts. Re-point after the user moves or scrolls the window, because markers stay at fixed screen positions.

Clicking any part of a marker (ring or box, arrow, or label) hides that whole marker, and a `marker-hidden` event (with `value` set to the marker number) reaches `watch`/`events`. Treat it as "seen, out of my way", not as a request to re-point. Markers swallow clicks, so the user must hide one before clicking the control under it. Say so when the next step is a click on the marked spot. Everything outside markers is click-through.

The markers are only a display. Software clicks are not observable, so confirm them by voice or by checking the app.

## Observing hardware and evaluating chords

Never guess whether the user pressed the right control—verify from live telemetry:

- **Snapshot:** `apc64-overlay state` returns current mode, ownership, held controls, held notes, `currentChord`, `chordTrail`, `noteCalibration`, strip positions, active sequence progress, and `latestSeq`.
- **Blocking live stream (preferred while waiting for the user to act):** `apc64-overlay watch --from <latestSeq> --count <N>` emits newline-delimited event JSON as hardware inputs arrive and exits after `N` events.
- **Polling fallback:** `apc64-overlay events <latestSeq>` returns only events newer than `latestSeq`.
- **Note-mode calibration:** in `note` mode, the APC64 only sends MIDI notes on `APC64 Notes`, not pad coordinates. Check `noteCalibration` in `state` before expecting Note-mode pads to illuminate on the HUD or auto-advance. If absent, run `apc64-overlay calibrate start` (guides a 2-tap bottom-left then top-right corner tap) or `apc64-overlay calibrate set <bottom-left> <top-right>`.
- **Chord coaching:** read `currentChord.symbol` (held chord) and `chordTrail` (recent chords) from `state` to evaluate harmonic exercises directly.

## Hardware limits and guarded SysEx edits

- **Firmware 1.2.1.6 blind spots:** Step Sequencer patterns and saved steps, Note/Chord scale/root/octave configuration, and device-owned pad LEDs outside Session view are not exposed over MIDI or SysEx. Do not claim to inspect them or expect auto-advance on them; confirm those verbally with the user.
- **Guarded writes only:** always prefer `global-set`, `project-pad`, and `project-strip` over raw `write-global`/`write-project`. Guarded commands read the live block, save a timestamped binary backup under `~/Library/Application Support/APC64Overlay/backups/`, patch only requested fields while preserving unknown/reserved bytes, verify read-back byte-for-byte, and auto-rollback on mismatch or timeout.
- **User confirmation:** ask before modifying global settings (`global-set`) or persistent project slots `1..24`, and run `apc64-overlay backup --all` before bulk project edits. Slot `0` is the live edit buffer.
- **Recovery:** if a guarded write reports `rolled back` or timeout, check `connected` and `ownership` in `state` before retrying; never fall back to raw `write-global`/`write-project` to force a failed write.
