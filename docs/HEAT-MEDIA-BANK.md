# H.E.A.T. MSVP Media Bank

This note covers the Phase B vertical slice added to `MidiVideoSyphonBeats` in
this repository. It is a rehearsal instrument, not a stage-certified replacement
for the existing rig-tuned endpoint behavior.

## What changed

- `MidiVideoSyphonBeats/MediaBank.pde` (new) owns the manifest, clip loading,
  bounded preload, freeze/retrigger, clock-quantized launch/loop, render
  resolution, effect engine, and visual memory.
- `MidiVideoSyphonBeats/MidiVideoSyphonBeats.pde` loads the bank, renders a
  clean buffer, sends that buffer to Syphon, and draws operator HUD only on the
  local window.
- `MidiVideoSyphonBeats/Presets.pde` adds the three H.E.A.T. placeholder scene
  presets (`heat_payday`, `heat_whips`, `heat_yahoo`).
- `MidiVideoSyphonBeats/ActionRouter.pde` resolves those preset names.
- `MidiVideoSyphonBeats/RigMapping.pde` exposes frZone energy to visual memory
  through canonical Ch 15 CC 20.
- `data/heat/media_bank.json` and eight generated 320x180 placeholder MP4s are
  the local media bank.

The existing generic sketch mode and rig-tuned endpoint mode are preserved.
MSVP still never creates or sends MIDI clock; it remains a follower.

## Manifest

`MidiVideoSyphonBeats/data/heat/media_bank.json` is the source of truth. It is
local JSON, loaded relative to the sketch data folder. Required/important fields:

| Field | Meaning |
|---|---|
| `defaultClipId` | Clip selected at startup |
| `renderWidth` / `renderHeight` | Clean Syphon/render resolution (320–3840 / 240–2160) |
| `maxPreloadedClips` | Maximum open `Movie` objects (1–4, default 2) |
| `clockQuantizedLaunch` | Start a selected clip on a beat boundary when clock is present |
| `clockQuantizedLoop` | Re-enter the loop region on a beat boundary when clock is present |
| `clips[].id` | Stable clip ID used by OSC/MIDI |
| `clips[].file` | Safe relative path under `data/`; no absolute paths or `..` |
| `clips[].loopStartSec` / `loopEndSec` | Bounded loop region |
| `clips[].defaultSpeed`, `speedMin`, `speedMax` | Playback speed range |
| `clips[].direction` | `1` forward, `-1` reverse (passed as signed playback speed) |
| `clips[].seed` | Deterministic seed for effects tied to that clip |
| `clips[].loopEnabled` | Per-clip loop toggle (default true) |

The validator enforces unique IDs, safe relative paths, existing files, valid
loop regions, speed bounds, default-speed containment, direction values, and at
least eight clips for the H.E.A.T. bank. If the manifest is missing or malformed,
MSVP falls back to `video.mp4` as a single built-in clip and reports the status
in the HUD; it never scans the network or loads outside `data/`.

If a selected clip is missing or fails to open, MSVP keeps the last usable clip
or outputs a clean black frame and reports the error in the HUD. It does not
fall through to an unrelated file.

## Playback controls

Clip selection is persistent until another clip is selected. Freeze, retrigger,
speed, direction, and loop act on the active clip.

### MIDI (Ch 10 unless noted)

| CC / note | Action |
|---|---|
| Note 63 | Positive-velocity note-on sets blackout; note-off or zero-velocity note-on clears it (both runtime modes) |
| Note 72–79 | Select `clip_01`–`clip_08` and retrigger |
| CC 80 | Damage memory (0–127 → 0–1) |
| CC 81 | Residue memory |
| CC 82 | Pressure memory |
| CC 83 | Recovery memory |
| CC 84 | Freeze (on) / resume (off) |
| CC 85 | Retrigger (value > 0) |
| CC 86 | Clip speed normalized 0–127 |
| CC 87 | Direction (below 64 = reverse, otherwise forward) |
| CC 88 | Loop (on/off) |
| CC 64 | Manual override active (suppresses reactive memory) |
| CC 120 / 121 | Reset all memory |
| Ch 15 CC 90 | Manual analysis depth (0–127 → 0–1) |

Proposed, not yet allocated by live-rig authority: Ch 10 note 70 for a physical
momentary blackout toggle. After authority allocation and physical verification,
opt in by setting `CFG_MIDI_BLACKOUT_PRESS_TOGGLE = true` in
`MidiVideoSyphonBeats/Config.pde` and rebuilding. In either runtime mode, each
positive-velocity note 70 press toggles the current blackout state; its note-off
and zero-velocity note-on are ignored. Note 70 is incompatible with an
explicit-state sender: repeated ON toggles and OFF does not clear it. Canonical
note 63 and OSC remain explicit-state controls and can clear the toggle. Verify
press, release, second press, zero-velocity release, note 63 and OSC recovery
on the actual controller and output before use. This control does not provide
MIDI clock or transport authority.

### OSC

| Address | Arguments | Action |
|---|---|---|
| `/msvp/clip/select` | string clip ID | Select clip (persistent) |
| `/msvp/clip/select` | `""` | Keeps the current clip (used by controller off messages) |
| `/msvp/clip/retrigger` | > 0 | Retrigger active clip |
| `/msvp/clip/freeze` | > 0 / 0 | Freeze / resume |
| `/msvp/clip/speed` | 0–1 | Set normalized speed |
| `/msvp/clip/direction` | negative / non-negative | Reverse / forward |
| `/msvp/clip/loop` | > 0 / 0 | Loop on/off |
| `/msvp/effect` | string type, 0–1 strength | Select effect (`rgb_displace`, `scanline_tear`, `accumulate`, `bit_shift`, `feedback`, `hold`) |
| `/msvp/effect/clear` | — | Clear effect/hold |
| `/msvp/memory/set` | name, 0–1 | Set one memory variable |
| `/msvp/memory/reset` | name or `all` | Reset memory |
| `/msvp/analysis/depth` | 0–1 | Manual analysis depth |
| `/rig/state/manual_override` | > 0 / 0 | Manual override on/off |
| `/rig/state/blackout` | > 0 / 0 | Blackout latch on/off |
| `/video/scene/payday` etc. | > 0 / 0 | H.E.A.T. placeholder scene override/release |

Clip IDs are also addressable as `/msvp/clip/<id>` for convenience.

## Effects and memory

The common effect interface is `(type, strength 0–1, seed)`. Implemented:

- `rgb_displace` — bounded RGB channel offset.
- `scanline_tear` — deterministic row tearing.
- `accumulate` — temporal accumulation into a bounded buffer.
- `bit_shift` — thresholded/low-bit-quantized pixel shift.
- `feedback` — bounded feedback into a separate buffer.
- `hold` — frame hold; retrigger/clear releases it.

Visual memory variables are `damage`, `residue`, `pressure`, and `recovery`,
each clamped to 0–1. They are reset manually by CC 120/121, CC 80–83, OSC, or
the controller's Reset Memory pad. Manual override (`/rig/state/manual_override`
or Ch 10 CC 64) bypasses reactive memory modulation. Memory modulates effect
strength; manual macro CCs still set the base parameters.

The existing beat-based `lines` and `rotate` effects still run when no custom
effect is active. A custom effect replaces the beat window while active.

## Provenance / adaptation

The effect semantics follow existing creative code in `glitchProcessing`; they
are implemented once in `MediaBank.pde` rather than duplicating 11 standalone
sketches:

- RGB displacement: `UnifiedGlitchLab.applyChannelShift` (lines 128–182),
  `ChannelShiftGlitch.copyChannel` (108–142), and temporal variants in
  `MotionCVGlitch.applyTemporalRgbLag` (143–186).
- Scanline tearing: `ScanlineTearGlitch.applyScanlineTear` (88–142) and the
  motion-gated segments in `MotionCVGlitch.applyIrregularScanlines` (188–238).
- Temporal accumulation: ring-buffer history in `MotionCVGlitch` (33, 87–135)
  and `HybridCVGlitch` (38, 92–140); MSVP's `accumulate`/feedback use
  `accumulateBuffer`/`feedbackBuffer` instead of a 12-frame full history.
- Bit shift: `UnifiedGlitchLab.applyBitShift` (207–226) and the original
  `video_glitch` pixel loop (50–69), including the `| 0xFF000000` alpha guard.
- Hold/retrigger and true feedback: no existing reusable primitive; those are
  new in `MediaBank.pde` (`heldFrame`, `feedbackBuffer`, `retriggerClip`).
  `GlitchSort_v01b10.munge` (1244–1283) is a snapshot restore, not a live hold.

No shared library or helper exists in `glitchProcessing`; keeping this self-contained
avoids a new dependency and preserves the MSVP sketch's build.

## Clean output vs HUD

Syphon receives `renderBuffer` only, scaled from the manifest render resolution.
The local window shows that buffer plus the operator HUD and diagnostics. Toggling
the HUD (`?`) does not change the Syphon payload. Blackout sends a clean black
buffer and is latched until explicitly released.

## Verification

From this repository:

```sh
python3 tools/validate_media_bank.py MidiVideoSyphonBeats/data/heat/media_bank.json
python3 -m unittest discover -s tests -v
rm -rf /tmp/msvp-build
processing-java --sketch=MidiVideoSyphonBeats --output=/tmp/msvp-build --build
```

The build compiles. GUI/Syphon/MIDI runtime has not been claimed here; see the
H.E.A.T. dossier for the physical test checklist and unverified assumptions.

## Generated placeholders

The eight clips are generated 320x180, 12 fps, 2-second H.264 placeholders
(clip_01–clip_07 use testsrc2 patterns; clip_08 is black). No reference
recordings were found in the queried music library, so no tempos, structures, or
artist interpretations were inferred. These are not band footage and are not
committed as performance media.