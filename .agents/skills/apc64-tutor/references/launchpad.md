# Launchpad Pro MK3

Rules for tutoring on the Novation Launchpad Pro [MK3] while it is the active device (`state.device` is `launchpad`).

## Ownership

- **Observe (default, `ownership: passive`):** Live mode stays the device's own. Note, Chord, Custom and Sequencer keep playing into the DAW; the overlay sees played notes (chords, Note calibration) and every layout change (`currentMode`), but not button presses or pad positions.
- **DAW mode (`claim`, `ownership: daw-host`):** Session view becomes host-drawn and buttons report on the DAW port, so presses and guided-step auto-advance work for buttons. Note, Chord, Custom and Sequencer still play into the DAW.
- **Programmer (`mode programmer`, `ownership: programmer`):** every pad and button reports its position and all 106 LEDs are host-lit. Pads stop playing musical layouts, so use it only for exercises that need exact positions or lighting, then run `mode live` (or `release`).
- `release` leaves Programmer and DAW mode. Switching to the APC64 with `device apc64` also releases the Launchpad.

## Observability

- Auto-advance works for layout changes (pressing SESSION, NOTE, CHORD, CUSTOM, SEQUENCER or PROJECTS reports the new layout), for buttons in DAW mode, and for pads and buttons in Programmer mode. It also works for Note-layout pads after `calibrate`.
- Sequencer steps, Note-mode scale, root and octave, Custom mode contents and setup values cannot be read; confirm them by voice.
- `deviceLights` mirrors app lights only in Programmer mode and in host-drawn Session view. Other layouts draw their own pads.

## Controls

- Pads are `pad:<row>,<col>` with row 1 at the top; negative indices count from the bottom or right (`pad:-1,1` is bottom-left).
- Top row: `shift`, `left`, `right`, `session`, `note`, `chord`, `custom`, `sequencer`, `projects`, `logo` (light only).
- Left column, top to bottom: `up`, `down`, `clear`, `duplicate`, `quantise` (`quantize` accepted), `fixed-length`, `play`, `record`. Right column: `scene:1`..`scene:8`, top to bottom.
- Under the grid: `track:1`..`track:8` (Track Select) and `track-control:1`..`track-control:8` (Record Arm, Mute, Solo, Volume, Pan, Sends, Device, Stop Clip). `setup` has no MIDI; it can be highlighted on the HUD but never observed.
- APC64-only commands (`oled`, `strip-led`, `global`, `project`, `backup` and their write forms) are refused.

## Lighting

- `led <ctrl> <color> [steady|flash|pulse]` needs DAW mode (Session view) or Programmer mode. Flash alternates once per beat and pulse spans two beats, synced to MIDI clock or 120 BPM.
- `rgb <ctrl> <#RRGGBB|name>` needs Programmer mode.
- `led-clear` turns off every light the overlay set.

## Unverified until checked on hardware

macOS port names, which port accepts SysEx (setup messages go to both MIDI and DAW ports), the exact layout-report bytes, button CC press and release values, Programmer-mode aftertouch, and palette RGB values. If the HUD or `state` disagrees with what the user sees, trust the user and report the mismatch.
