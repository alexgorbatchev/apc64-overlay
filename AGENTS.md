# APC64 Overlay

Native macOS floating HUD and CoreMIDI/SysEx proxy for the Akai APC64.

## Build and checks

- `just check`: runs `swift test` and `swift build`; required before committing code changes.
- `just test`: runs unit, protocol, proxy, and Unix-socket streaming tests (`Swift 5.9+`, macOS 13+).
- `just run`: builds and launches `.build/debug/apc64-overlay` (pass `--passive` when Ableton Live or Bitwig owns the APC64 `DAW` port).
- **UI snapshots:** macOS Screen Recording blocks live desktop capture in headless sessions. Render deterministic 2× Retina HUD snapshots via `env APC64_SNAPSHOT_DIR="$PWD/.state/screenshots/<label>" swift test` and keep temporary artifacts under `.state/` (git-ignored).

## Tutor agent skill

- Load [apc64-tutor](.agents/skills/apc64-tutor/SKILL.md) whenever operating `apc64-overlay` to tutor, coach, or guide a user on an Akai APC64.
- **Keep the tutor skill synchronized with app changes:** whenever any edit changes CLI commands, flags, control IDs, `state`/`events`/`watch` JSON fields, DAW ownership rules, Note calibration, chord recognition, LED/OLED/strip parameters, guarded SysEx keys/flags, or documented firmware limits, update [apc64-tutor/SKILL.md](.agents/skills/apc64-tutor/SKILL.md) and [cli-and-state.md](.agents/skills/apc64-tutor/references/cli-and-state.md) (plus `CLI.printUsage()` and [README.md](README.md) when user-facing CLI usage changes) in the same change.
- Load `skill-writer` before revising files under `.agents/skills/apc64-tutor/`.

## Repository hygiene

- Never commit manual PDFs, personal logs, screenshots, device serials, or machine-specific paths.
- Keep test artifacts and temporary Unix sockets out of `~/Library/Application Support/APC64Overlay/`; pass temporary `runtimeDirectory` and `backupsDirectory` overrides in unit tests.
