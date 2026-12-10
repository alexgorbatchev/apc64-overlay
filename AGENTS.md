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

## Tutor agent skill

- Load [padcoach-tutor](.agents/skills/padcoach-tutor/SKILL.md) whenever operating `padcoach` to tutor, coach, or guide a user on an Akai APC64 or a Launchpad Pro MK3.
- **Show every device instruction on the HUD:** whenever you ask the user to press, hold, play or find anything on a connected controller, including during development and hardware checks, put the same instruction on the HUD with `padcoach show` or a `seq` in the same turn. Use a `seq` for several steps, even when the device cannot report the presses. Never give device instructions in prose alone.
- **Keep the tutor skill synchronized with app changes:** whenever any edit changes CLI commands, flags, control IDs, `state`/`events`/`watch` JSON fields, DAW ownership rules, Note calibration, chord recognition, LED/OLED/strip parameters, guarded SysEx keys/flags, or documented firmware limits, update [padcoach-tutor/SKILL.md](.agents/skills/padcoach-tutor/SKILL.md), [cli-and-state.md](.agents/skills/padcoach-tutor/references/cli-and-state.md) and, for Launchpad changes, [launchpad.md](.agents/skills/padcoach-tutor/references/launchpad.md) (plus `CLI.printUsage()` and [README.md](README.md) when user-facing CLI usage changes) in the same change.
- Load `skill-writer` before revising files under `.agents/skills/padcoach-tutor/`.

## Repository hygiene

- Never commit manual PDFs, personal logs, desktop or device screenshots, device serials, or machine-specific paths. The only committed images are the README renders in `docs/images/`, produced by `just readme-images` from simulated state; regenerate them there instead of adding captures.
- Keep test artifacts and temporary Unix sockets out of `~/Library/Application Support/PadCoach/`; pass temporary `runtimeDirectory` and `backupsDirectory` overrides in unit tests.
