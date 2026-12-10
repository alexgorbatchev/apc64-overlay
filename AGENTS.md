# PadCoach

Native macOS visual aid for voice-to-voice LLM tutoring on the Akai APC64 and the Novation Launchpad Pro [MK3], one device at a time: a floating HUD, CoreMIDI/SysEx proxy and CLI that the tutoring agent drives to show controls, drills, lights, screen pointers and manual pages.

## Build and checks

- `just check`: runs `swift test` and `swift build`; required before committing code changes.
- `just test`: runs unit, protocol, proxy, and Unix-socket streaming tests (`Swift 5.9+`, macOS 13+).
- `just run`: builds and launches `.build/debug/padcoach` (pass `--passive` when Ableton Live or Bitwig owns the APC64 `DAW` port).
- **Releases:** run `just release <semver>` on a Mac with the Developer ID key and the `AppleNotarization` notarytool profile, from a clean `main` that matches `origin/main`. It runs `just check`, signs `PadCoach.app` with the hardened runtime, notarizes and staples it, verifies the archive with Gatekeeper, then tags and publishes `PadCoach_darwin_arm64.tar.gz` plus `checksums.txt`. CI cannot notarize, so never publish releases from GitHub Actions. Keep the asset names fixed: `install.sh` fetches them from the latest release. Rewrite the generated notes as a `## Summary` after publishing.
- **UI snapshots:** macOS Screen Recording blocks live desktop capture in headless sessions. Render deterministic 2× Retina HUD snapshots via `env PADCOACH_SNAPSHOT_DIR="$PWD/.state/screenshots/<label>" swift test` and keep temporary artifacts under `.state/` (git-ignored).

## Code layout

- `Sources/OverlayCore`: device-neutral primitives (socket and response plumbing, MIDI framing and port bridge, guided steps, chord analysis, light mirroring, control geometry and outline shapes, screen pointer, manual library and viewer, persisted UI state, fonts). It must not import or name a device module; it reaches device knowledge through `DeviceCatalog`, `FaceplateGeometry`, `MIDIPortSelection`, `ManualSource` and the viewer source protocols.
- `Sources/APC64Kit`: everything APC64-specific (palette, protocol and decoding, faceplate geometry and artwork, control catalog, guide source).
- `Sources/LaunchpadKit`: everything Launchpad Pro [MK3]-specific (control map, protocol and decoding, palette, faceplate geometry, catalog, guide source). Its protocol follows Novation's Programmer's Reference; port names, SysEx routing, layout-report bytes, button CC values and palette RGB are unverified until checked on hardware.
- `Sources/PadCoach`: the executable (model, commands, HUD view, CLI, app delegate).
- Build support for another controller as its own device module on top of `OverlayCore`. Before adding device code, check whether `OverlayCore` already provides the primitive; extend it there when the behaviour is not device-specific instead of duplicating it in a device module.

## APC64 hardware facts

Verified on a real APC64 (firmware 1.2.1.6) unless marked otherwise. Record new hardware findings here when they are confirmed.

- **Device Mode must be Ableton Live.** In Standalone (Global menu row 3, pad 2) the device accepts the 0x1C takeover silently but disables Session view, ignores host LEDs, OLED and view requests, and its buttons send nothing. Bitwig's start-up order (0x1B, 0x19, identity, then 0x1C after the reply) does not change this. Switch: hold SHIFT, press CUSTOM, then row 3 pad 1. Global Settings byte 20 holds the mode (0 Live, 1 Standalone); the user guide (pp. 12, 19) agrees.
- **Pad-mode values (0x19)** follow the order in Ableton's APC64 script: 0 Session, 1 Overview, 2 Note, 3 Chord, 4 Note Config, 5 Drum, 6 Step Seq, 7 Step Seq Config, 8 Project, 9 Custom, 10 Global. Pressing NOTE again toggles Note ↔ Note Config. The device reports views the user picks but not views the host requests.
- **OLED:** three text lines (rows 0–2, up to 14 characters each). After about a minute without input, the display sleeps to the AKAI logo; a pad press wakes it with the host text intact, so do not resend text to fix the logo.
- **Note view layout is not readable over MIDI** (root, scale, octave, in-key layout). Pads send notes on the Notes port; map them with `calibrate start`, which measures in-key scale layouts from the bottom row and the pad above its first pad (in-key layouts repeat notes across rows).
- **Note-on in Note view goes to the Notes port, which openDAW reads**; the app only takes the DAW port.
- **References:** Ableton's decompiled APC64 remote script (`gluon/AbletonLive12_MIDIRemoteScripts`, `APC64/`) and `esazhin/apc64-control` (`PROTOCOL-SPEC.md`, `NOTES-daw-mode.md`) are reliable. `DanimanX/FreeAPC64` and `DanimanX/ReplicantSynthDesktop` contradict verified behaviour (wrong mode IDs and settings offsets) and were never run on hardware; use them only as leads.
- **Running the app from an agent shell:** start `.build/debug/padcoach` as a harness-tracked background command. A `&` job inside a one-off shell is killed when that shell exits.

## Tutor agent skill

- Load [padcoach-tutor](.agents/skills/padcoach-tutor/SKILL.md) whenever operating `padcoach` to tutor, coach, or guide a user on an Akai APC64 or a Launchpad Pro MK3.
- **Show every device instruction on the HUD:** whenever you ask the user to press, hold, play or find anything on a connected controller, including during development and hardware checks, put the same instruction on the HUD with `padcoach show` or a `seq` in the same turn. Use a `seq` for several steps, even when the device cannot report the presses. Never give device instructions in prose alone.
- **The HUD is hands-free:** the user's hands stay on the controller and the voice agent drives drills, cues and dismissal through the CLI. Do not add HUD buttons for drill control; keep only the manual toggle and Quit (✕). Give feedback visually on the HUD (highlights, numbered presses, the green check, DONE) instead.
- **Keep the tutor skill synchronized with app changes:** whenever any edit changes CLI commands, flags, control IDs, `state`/`events`/`watch` JSON fields, DAW ownership rules, Note calibration, chord recognition, LED/OLED/strip parameters, guarded SysEx keys/flags, or documented firmware limits, update [padcoach-tutor/SKILL.md](.agents/skills/padcoach-tutor/SKILL.md), [cli-and-state.md](.agents/skills/padcoach-tutor/references/cli-and-state.md) and, for Launchpad changes, [launchpad.md](.agents/skills/padcoach-tutor/references/launchpad.md) (plus `CLI.printUsage()` and [README.md](README.md) when user-facing CLI usage changes) in the same change.
- Load `skill-writer` before revising files under `.agents/skills/padcoach-tutor/`.

## Repository hygiene

- Never commit manual PDFs, personal logs, desktop or device screenshots, device serials, or machine-specific paths. The only committed images are the README renders in `docs/images/`, produced by `just readme-images` from simulated state; regenerate them there instead of adding captures.
- Keep test artifacts and temporary Unix sockets out of `~/Library/Application Support/PadCoach/`; pass temporary `runtimeDirectory` and `backupsDirectory` overrides in unit tests.
