# PadCoach CLI Contract and State Schema

Reference for non-obvious control IDs, JSON fields, LED parameters, and guarded SysEx flags not expanded in `padcoach --help`.

## Control IDs (128 controls)

- **Pads (64):** `pad:<row>,<col>` where row `1..8` runs top-to-bottom and col `1..8` runs left-to-right. Negative indices `-1..-8` count from bottom or right (`pad:-1,1` → `pad:8,1`, `pad:-3,4` → `pad:6,4`, `pad:-1,-1` → `pad:8,8`).
- **Top mode & transport row (9):** `session`, `note`, `chord`, `step-seq`, `project`, `custom`, `play`, `stop`, `record`.
- **Left column (17):** `device`, `volume`, `pan`, `send`, `channel-strip`, `off`, `tempo`, `clear`, `duplicate`, `fixed-length`, `quantize`, `undo`, `shift`, `track-record`, `track-mute`, `track-solo`, `track-stop`.
- **Scene launch column (8):** `scene:1`..`scene:8` (top to bottom).
- **Touch strips (8):** `strip:left:1`..`4` (hardware strips 1–4), `strip:right:1`..`4` (hardware strips 5–8).
- **Track rows (16):** `track:1`..`8`, `track-control:1`..`8`.
- **Navigation, display & encoder (6):** `left`, `right`, `up`, `down`, `oled`, `encoder`.
- **Neutral target:** `none`.

Invalid control IDs fail with `error:` and exit code `2`.

## `state` JSON fields

Key top-level fields returned by `padcoach state` (alias `status`). With the Launchpad active, APC64-only fields (`dawModeActive`, `stripValues`, `oledLines`, `serial`, `globalSettings`) are absent:

| Field | Type / Values | Meaning |
|---|---|---|
| `device` | `"apc64" \| "launchpad"` | Active device; the remaining fields describe it |
| `connected` | `bool` | At least one MIDI port of the active device detected |
| `ownership` | `"daw-host" \| "passive" \| "standalone" \| "offline"`, plus `"programmer"` on the Launchpad | Current proxy ownership state; `standalone` means the APC64's Device Mode blocks host control until it is switched to Ableton Live |
| `dawModeActive` | `bool` | Whether DAW host SysEx mode is claimed |
| `currentMode` | `"session" \| "overview" \| "note" \| "chord" \| "drum" \| "step-seq" \| "project" \| "custom" \| "unknown"` | Last mode reported by hardware (`0x19`) or set via `mode` |
| `page` | `int` (Launchpad only) | Page of the current Launchpad layout (Custom 0–7, Sequencer views 0–3); `currentMode` holds the layout name, e.g. `note`, `sequencer`, `programmer` |
| `shiftHeld` | `bool` | Live physical Shift state |
| `heldControls` | `[string]` | Currently held DAW controls plus calibrated Note-mode pads |
| `heldNotes` | `[int]` | Currently held MIDI note numbers (`0..127`) |
| `currentChord` | `{symbol, root, bass, quality, notes}` (optional) | Live recognized chord when >= 2 pitch classes are held |
| `chordTrail` | `[string]` | Most recent recognized chord symbols (newest first, up to 16) |
| `noteCalibration` | `{bottomLeftNote, bottomLeftName, topRightNote, topRightName, colStep, rowStep, layoutGuess, assumed}` (optional) | Active Note-view pad mapping persisted across launches |
| `stripValues` | `{"1".."8": 0.0..1.0}` | Normalized 14-bit touch-strip positions |
| `oledLines` | `{"0": string, "1": string, "2": string}` | Last host-written OLED text rows |
| `deviceLights` | `{"<control-id>": {rgb: "#RRGGBB", behavior, source}}` (optional) | Lights mirrored on the HUD: `source` is `host` (your `led` commands, Session view, daw-host only) or `project` (slot 0 colours, Custom view); `behavior` uses the `led` codes |
| `screenMarkers` | `[{number, kind, rect{x,y,width,height}, color, hidden, text?, window?{id, owner, bounds}}]` (optional) | Screen-pointer markers in global display points (`kind` is `point` or `box`; `hidden` once the user clicks the marker away) |
| `manualPage` | `{page, highlights[rect], caption?}` (optional) | User-guide page open in the viewer; highlight rects are page points, top-left origin |
| `sequence` | `{title, autoAdvance, currentStep, totalSteps, finished, steps[]}` (optional) | Active step list with per-step `observed` and `completed` flags |
| `latestSeq` | `int` | Monotonic sequence number for `events <seq>` and `watch --from <seq>` |
| `recentEvents` | `[event]` | Up to 20 most recent events (`seq`, `timestamp`, `source`, `kind`, `message`, plus optional `controlId`, `channel`, `note`, `controller`, `value`, `mode`) |
| `firmware`, `serial` | `string` (optional) | Populated once `identity` reply is received |

## Screen pointer

- **Coordinates:** global display points have their origin at the primary display's top-left with y growing downward, matching `windows` bounds. `--window <app|id>` makes x,y relative to that window's top-left. It matches the frontmost on-screen window whose owner name contains the text (case-insensitive), or the exact window ID. `--px` (requires `--window`) divides by that display's `scale`, for coordinates measured in a `screencapture -o -l <id>` image.
- **Validation:** `point` fails with `error:` when no window matches, the target centre lies outside the window or every display, or a 17th marker is added. Failed calls leave existing markers unchanged.
- **Colors:** `--color` accepts the same names, palette indices, and `#RRGGBB` values as `led`, rendered as exact RGB. Default is `yellow`.
- **Events:** clicking a marker emits `{source: "HUD", kind: "marker-hidden", value: <number>}`.
- **`windows`** omits this app's own windows, non-normal layers, and windows smaller than 40×40 points. `title` is present only when macOS exposes it.

## User guide

- **Storage:** the guide is cached at `~/Library/Application Support/PadCoach/manual/`, and `manual image` writes `renders/page-<n>.png` there unless `--out` is given. `manual status` reports `installed`, `pages`, `path`, and `showing` (the open page).
- **Output:** `manual search` and `manual text` print plain text, not JSON. `search` prints `no matches for "<query>"` when nothing matches, and `--limit` defaults to 10 pages.
- **Highlights:** `--find` resolves on the requested page only, and repeated `--find`/`--box` flags combine. Boxes outside the page fail.
- **Viewer state:** window frames, the open page, and whether the viewer is open persist in `$XDG_STATE_HOME/padcoach/ui-state.json` (default `~/.local/state`), alongside the HUD frame. `clear` and `manual hide` close the viewer without raising `manual-closed`; a failed HUD download raises `manual-error` with the reason in `message`.

## LEDs, OLED, and touch-strip parameters

- **Color syntax** (`led`, `strip-led`, `oled-color`, `project-pad`, `project-strip`): accepts palette index `0..127`, named color (`off`/`black`, `dim`/`dimwhite`, `gray`/`grey`, `white`, `red`, `orange`/`amber`, `yellow`, `lime`, `green`, `mint`, `teal`, `cyan`, `blue`, `purple`/`violet`, `magenta`, `pink`), or `#RRGGBB` hex (snapped to the nearest of the 128 hardware palette entries for MIDI commands, exact RGB bytes for Project SysEx).
- **`led <ctrl> <color> [behavior]`:** `behavior` is `0..15` (MIDI channel offset, default `6` = 100% solid). Values `0..6` step solid brightness (`0` = 10% up to `6` = 100%); `7..15` select hardware pulse/blink rates. For single-LED buttons, `color=0`/`off` turns the LED off and any non-zero color lights it using `behavior`.
- **`strip-led <1..8> <mode> [color] [value14Bit]`:** `mode` values: `0` = off, `1` = unipolar bar, `2` = unipolar peak/accent, `3` = bipolar bar around center dot, `4` = bipolar accent. `value14Bit` is `0..16383` (midpoint `8192`).
- **`oled <0|1|2> <text>`:** writes one of the three OLED lines, truncated to 14 printable ASCII characters.

## Guarded SysEx editing keys and flags

All guarded commands return the verified decoded object plus `backupPath` and `"verified": true`, or `error:` after rolling back.

- **`global-set <key=value> ...`:**
  - `mode` / `device-mode`: `ableton` (`ableton-live`, `0`) | `standalone` (`1`)
  - `sync` / `standalone-sync`: `internal` (`0`) | `usb` (`1`) | `din` (`midi`, `2`)
  - `sync-out-usb`, `sync-out-midi`: `on` | `off` (`1`/`0`, `true`/`false`)
  - `led-level` / `led` / `brightness`: `25` | `50` | `75` | `100` (or `0`..`3`)
  - `drum:1`..`drum:16`: MIDI note number (`0..127`) or note name (e.g., `C2`, `F#3`)
  - `cv-source:1`..`cv-source:8`: `0..31`
  - `cv-channel:1`..`cv-channel:8`: `1..16`
- **`project-pad <0..24> <pad-id> [flags]`:**
  - `--note <0..127|name>`, `--channel <1..16>`, `--aftertouch <on|off>`, `--color` / `--rest-color <color>`, `--pressed-color <color>`, `--outputs <0..7>`
- **`project-strip <0..24> <1..8> [flags]`:**
  - `--resolution <7|14>`, `--cc <0..127>`, `--lsb <0..127>`, `--channel <1..16>`, `--color` / `--bar-color <color>`, `--indicator-color <color>`, `--outputs <0..7>`, `--bipolar <on|off>`
