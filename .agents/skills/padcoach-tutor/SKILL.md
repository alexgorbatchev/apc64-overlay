---
name: padcoach-tutor
description: Use when tutoring, coaching, or guiding a user hands-free on an Akai APC64 or a Novation Launchpad Pro MK3 with padcoach, including switching the active device, setting up visual HUD cues or multi-step sequences, pointing at on-screen DAW or app controls such as openDAW in a browser, looking up or showing pages of the device's user guide or manual, inspecting live controller state or chords, streaming MIDI events, calibrating Note-mode pads, driving hardware LEDs, OLED, or modes, or performing guarded SysEx edits.
author: alexgorbatchev
metadata:
  created_on: 2026-12-09 11:23
  last_modified: 2026-12-09 23:10
  status: current
---

Load [CLI contract and state schema](references/cli-and-state.md) before constructing non-pad control IDs, parsing `state` JSON fields, setting LED animation channels or strip modes, resolving a `point` coordinate error, or running `global-set`, `project-pad`, or `project-strip`. Run `padcoach --help` for full subcommand syntax. Load [Launchpad Pro MK3](references/launchpad.md) whenever the active device is the Launchpad, before sending any Launchpad command or naming its controls.

## Session startup and DAW ownership

1. Check whether the HUD/proxy is running with `padcoach state`. Exit code `2` with `error: overlay is not running` means the app is not launched; start an installed release with `open -a PadCoach` (add `--args --passive` when Ableton Live or Bitwig owns the APC64), or run `just run` from a checkout. If `padcoach` is not found, install it with the README's install command.
2. Confirm the device: `state.device` is `apc64` or `launchpad`, and `padcoach device` lists both with their connection. The overlay shows one device at a time (the only connected one, else the last chosen). When the user is learning the other device, run `padcoach device <apc64|launchpad>`; switching closes the current guided steps and manual page and releases the previous device. Control IDs, colours, the manual and device commands follow the active device.
3. Match APC64 ownership to the user's host before sending any APC64 hardware output (Launchpad ownership is in its reference):
   - **openDAW or standalone:** keep default `daw-host` mode (`claim`). Notes, velocity, poly aftertouch, and custom CCs continue flowing to `APC64 Notes` and `APC64 Custom` while the proxy receives DAW-port presses, mode reports, and touch strips and can drive OLED and Session LEDs.
   - **Ableton Live or Bitwig:** launch with `--passive` or run `padcoach release`. Do not run `claim`, `mode`, `led`, `led-clear`, `oled`, `oled-color`, or `strip-led` while another DAW owns the `DAW` port.
   - **`ownership` is `standalone`:** the APC64's Device Mode is Standalone, so it ignores host control: no button presses, mode reports, LEDs or OLED, and output commands return `error:`. The app shows the switch on the HUD (hold SHIFT, press CUSTOM, then the leftmost lit pad in row 3) and claims the device as soon as it reads Ableton Live mode. Point the user at the HUD; ask before using `global-set device-mode=ableton` instead.
4. If `connected` is `false` in `state`, tell the user no USB MIDI ports for the active device are visible and continue only HUD-only instruction until hardware appears.

## Hands-free voice tutoring loop

The user's hands stay on the controller and communication is over voice. The HUD has no interactive confirmation buttons (only Manual and Quit); never instruct the user to click anything in the HUD to confirm a step.

- **Never prose alone:** every spoken or written instruction to press, hold, play or find a control must be on the HUD in the same turn. This applies to setup steps the device cannot report, such as Global menu changes.
- **What the HUD and device show:** the current step has bordered highlights (HOLD in orange, presses with arrows; numbered 1, 2… when a step has a hold or several presses), and the APC64 pulses that step's controls itself, so do not light upcoming steps with `led`: a lit or flashing control reads as the next press. Device state (lights, the active view, held controls) is colour only. A correct press flashes a green check; a finished drill shows DONE.
- **Single cues:** use `padcoach show <ctrl...> [--hold <ctrl>] [--color <c>] [--oled <t>] [--text <t>] [--expect <t>]`.
- **Multi-step drills:** build incrementally so an error on step N never discards earlier steps:
  1. `padcoach seq start "<title>" [--auto-advance]`
  2. `padcoach seq add <ctrl...> [flags]` for each step. If a step returns `error:`, fix that command and retry; prior steps stay intact.
  3. Adjust live sequences in place with `seq replace <1..N> ...` or `seq remove <1..N>` instead of rebuilding from scratch.
- **Spatial pad addressing:** prefer negative pad indices for bottom-up or right-to-left cues (`pad:-1,1` = bottom-left, `pad:-3,4` = 3rd row from bottom, 4th column from left, `pad:-1,-1` = bottom-right) rather than converting manually from top-left (`pad:1,1`).
- **Mirror expected physical feedback:** include `--color`, `--oled`, and `--expect` whenever the hardware should display a specific LED color or OLED readout.
- **Auto-advance discipline:** pass `--auto-advance` only when every step in the sequence is observable over MIDI (`DAW`-port buttons, mode changes, touch strips, encoder, or calibrated Note pads). When any step cannot be observed over MIDI, omit `--auto-advance` and advance verbally with `next`, `prev`, or `step <1..N>`.
- **Cleanup:** run `padcoach clear` (and `led-clear` if you lit Session LEDs) when finishing a drill so stale cues do not linger on screen. `clear` also removes screen markers.

## Pointing at on-screen software

Never describe a software control's location in prose ("the white key labeled C3, trace right until...") when you can point at it. `point` draws arrows, rings, and boxes above every app, including full-screen ones, and needs no Accessibility or Screen Recording permission.

1. Find the window with `padcoach windows <app>` (for example `windows chrome`). It returns window `id`, `bounds` in points, and display `scale`.
2. Locate the control: capture that window (for example `screencapture -o -l <id> out.png`) and measure the target in the screenshot's pixels.
3. Point with window-relative screenshot pixels so no conversion is needed: `padcoach point <x> <y> --window <id> --px [--box <W>x<H>] --text "<instruction>"`. Use `--box` for cells, keys, and buttons (x,y is the box's top-left corner) and a bare point for small icons. Without `--px`, coordinates are points; without `--window`, they are global points whose origin is the primary display's top-left (other displays can be negative).
4. For several targets, such as each step of a beat, add markers with `--add`. They are numbered, so refer to them by number aloud ("double-click where 2 points"). The layout keeps labels apart and stops arrows from crossing, even for adjacent grid cells.
5. Remove markers with `point clear` once the user acts. Re-point after the user moves or scrolls the window, because markers stay at fixed screen positions.

Clicking any part of a marker (ring or box, arrow, or label) hides that whole marker, and a `marker-hidden` event (with `value` set to the marker number) reaches `watch`/`events`. Treat it as "seen, out of my way", not as a request to re-point. Markers swallow clicks, so the user must hide one before clicking the control under it. Say so when the next step is a click on the marked spot. Everything outside markers is click-through.

The markers are only a display. Software clicks are not observable, so confirm them by voice or by checking the app.

## Using the user guide

Look facts up in the official APC64 User Guide instead of the web or memory, and show the user the page rather than reading it aloud at length. Page numbers are PDF pages (1–66), which match the guide's printed page numbers.

- **First use:** if a `manual` command reports `manual not installed`, run `padcoach manual fetch`. It downloads the guide and verifies it against a pinned checksum. A checksum mismatch means Akai published a new revision; report it rather than working around it.
- **Find:** `manual search <phrase>` returns one line per page (`p.30 (3×): matching line`). Then read only the pages you need with `manual text <page>`.
- **Look:** `manual image <page> [--find <phrase>]` writes a PNG and returns its path; read it when layout matters (pad tables, front-panel diagrams). Its pixels divided by `scale` give page points for `--box x,y,w,h`.
- **Show the user:** `manual show <page> --find "<phrase>" --text "<what to look at>"` opens a floating viewer with the phrase highlighted. `--find` prefers exact-case, whole-word matches, so use the guide's own capitalisation (`"STEP SEQ"` for the button). A phrase missing from the page fails with `error:`. Close it with `manual hide` when the step is done.
- **Know what the user sees:** while the viewer is open, `state` has `manualPage.page`. The user can open it from the HUD's book button, flip pages with ←/→ or h/l after clicking it, resize it, or close it. These raise `manual-opened`, `manual-page` and `manual-closed` events (`value` is the page number). Highlights and caption apply only to the page you showed and return when the user flips back to it. The viewer's position, size and page persist across restarts.

## Observing hardware and evaluating chords

Never guess whether the user pressed the right control—verify from live telemetry:

- **Snapshot:** `padcoach state` returns current mode, ownership, held controls, held notes, `currentChord`, `chordTrail`, `noteCalibration`, strip positions, active sequence progress, and `latestSeq`.
- **Blocking live stream (preferred while waiting for the user to act):** `padcoach watch --from <latestSeq> --count <N>` emits newline-delimited event JSON as hardware inputs arrive and exits after `N` events.
- **Polling fallback:** `padcoach events <latestSeq>` returns only events newer than `latestSeq`.
- **Note-mode calibration:** in `note` mode, the APC64 only sends MIDI notes on `APC64 Notes`, not pad coordinates. Check `noteCalibration` in `state` before expecting Note-mode pads to illuminate on the HUD or auto-advance. If absent, or `assumed` is `true` with `layoutGuess` `linear-assumed`, run `padcoach calibrate start`: the HUD asks for the bottom-left and top-right pads, and for in-key (scale) layouts continues through the bottom row and the pad above the bottom-left one (10 taps); a tap that does not fit restarts it. `calibrate set <bottom-left> <top-right>` covers only even chromatic grids. If `currentMode` is `unknown` (for example after the app restarts), run `padcoach mode note` while the user is in Note view. Calibrated pads light only while `currentMode` is `note`; a note on several pads credits the one the current step asks for; Chord and Step Seq notes are never mapped to pads.
- **Custom-mode pads:** in `custom` view (daw-host only) the app reads slot 0, the loaded project, and maps Custom-port notes to pads by their note and channel. Custom pad presses therefore appear in `heldControls` and events and can auto-advance, unless two pads send the same note on the same channel.
- **HUD mirror:** `state.deviceLights` lists the lights the HUD shows as certain. In Session view these are the LEDs you lit with `led` (the app repaints them whenever the device returns to Session, because the device wipes them). In Custom view they are the project's rest and pressed colours. Other views mirror nothing, because the device draws its own pads there. Colours approximate the hardware palette; whether each control is lit, and its brightness, pulse or blink, are exact.
- **Chord coaching:** read `currentChord.symbol` (held chord) and `chordTrail` (recent chords) from `state` to evaluate harmonic exercises directly.

## Hardware limits and guarded SysEx edits

- **OLED sleep:** after about a minute without input the OLED shows the AKAI logo; one pad press brings back your text, so do not rewrite it.
- **Silent pads:** if pad presses produce no events on any port and `currentMode` is `unknown`, cue NOTE (or SESSION) on the HUD; the press reports the view and pads send again.
- **Firmware 1.2.1.6 blind spots:** Step Sequencer patterns and saved steps, Note/Chord scale/root/octave configuration, and device-owned pad LEDs outside Session view are not exposed over MIDI or SysEx. Do not claim to inspect them or expect auto-advance on them; confirm those verbally with the user.
- **Guarded writes only:** always prefer `global-set`, `project-pad`, and `project-strip` over raw `write-global`/`write-project`. Guarded commands read the live block, save a timestamped binary backup under `~/Library/Application Support/PadCoach/backups/`, patch only requested fields while preserving unknown/reserved bytes, verify read-back byte-for-byte, and auto-rollback on mismatch or timeout.
- **User confirmation:** ask before modifying global settings (`global-set`) or persistent project slots `1..24`, and run `padcoach backup --all` before bulk project edits. Slot `0` is the live edit buffer.
- **Recovery:** if a guarded write reports `rolled back` or timeout, check `connected` and `ownership` in `state` before retrying; never fall back to raw `write-global`/`write-project` to force a failed write.
