# Piano Man — a personal piano-learning app

An app for learning piano from scratch: it shows notation with a moving cursor, listens to what you
play, tells you whether you hit the right notes, and advances the sheet. Built to be used at a
**Casio CDP-S110** (88 weighted keys, USB-MIDI) and to support **classical repertoire from freely
available MIDI/MusicXML sources**.

> Status: **working native app** — the original build steps 1–7 are done, plus all subsequent
> requested features: Find Music menu with download links, Play/Listen (Space to toggle) with
> Both hands, grand-staff view, chord preservation (no missing notes), continuous horizontal
> sheet strip with cursor auto-scroll, one sidebar item per imported piece with a hand picker,
> right-click Rename/Delete from Library, a fixed 88-key on-screen keyboard, and shared-origin
> MIDI timing. The only major planned feature
> not yet implemented is the microphone fallback.

## Implemented features (current build)

### Practice
The top bar has only view/hand selectors; practice actions live in one always-visible transport
bar with a BPM text field + stepper (30–240 BPM) and a reset-to-original-tempo button.
- **Practice** (wait-for-me, former Step mode) — the cursor waits on the expected note or chord;
  correct input advances (last event → completed state), wrong notes flash red on the sheet and
  on-screen keyboard with `✗ Heard G4 — play C4`, and the cursor stays. Chords accept their notes
  together or broken in any order (with a “still need …” prompt). **Hear it** plays the expected
  note/chord through the app sampler and any connected MIDI destination. **Restart** resets; ← →
  browse manually. Switching hands of the same piece preserves the adjusted BPM.
- **Timed run** (former Tempo mode) — sample-accurate metronome with a one-measure count-in,
  ±220 ms pitch/timing tolerance, nearest pending target matching, automatic output-latency
  compensation plus a ±150 ms trim. Notes/chords turn green on hit / red on miss, extra notes flash
  red, and the summary reports hits/total, accuracy, average timing error, late/early tendency,
  missed and extra counts. Chords create one target per pitch and aggregate status per chord.
- **Listen** — the **Listen** button or **Space** plays the current drill through the sampler and
  MIDI out at the chosen BPM. **R** (or **Restart**) resets the practice pointer to the first note
  and stops playback/timed run. The cursor follows the sounding note; judging pauses while
  listening; Stop releases notes; natural completion returns Practice to the first note. For
  imported two-hand pieces, a **Both hands** checkbox (off by default) plays both hands together in
  sync; the cursor follows the selected hand.
- **Progress** — saved to `~/Library/Application Support/Piano Man/progress.json`:
  `stepCompleted`, best tempo accuracy/hits/total, `lastPracticed`. Sidebar rows show checks,
  progress counts and best tempo percentages; the drill header repeats them as chips.
- **Practice-time tracking & statistics** — real MIDI note input is grouped into practice sessions
  (90 s idle timeout) and saved to `~/Library/Application Support/Piano Man/stats.json` every ~15 s.
  Each session records start/end, active seconds, notes played, and the source instrument
  (`kMIDIPropertyUniqueID`, manufacturer/model/display name from CoreMIDI). App playback/metronome
  output is not counted. The sidebar **Statistics** dashboard aggregates local-day/week/month/year
  totals, activity charts (last 30 days / 12 weeks / 12 months / 5 years), time-of-day distribution,
  current streak, and a per-piano donut breakdown using Swift Charts; sessions crossing local
  midnight or hour boundaries are split proportionally.

- **Settings window (⌘,)** — categorized into **Display** and **Import**. Display switches note
  names between Letter (C D E), fixed-do Solfège (Do Re Mi), and Japanese (ド レ ミ); the styling
  applies to the next-note display, on-screen keyboard, hints and feedback. Import holds the MIDI
  hands/grid/pickup options; the sidebar keeps the **Import Score…** button.

### Notation and views
- Custom native engraver (Swift + Canvas) for a MusicXML/MIDI subset: treble and bass clefs,
  key-signature symbols drawn on the staff plus key-aware accidentals (sharps/flats/naturals,
  deduplicated per measure), time signatures (including 3/4 and 12/8, with two-digit widths),
  whole–sixteenth note values with augmentation dots, stems and flags (two flags for sixteenths),
  ledger lines, stacked chord noteheads with chord stems, second-offset chord heads and staggered
  chord accidentals, dynamic vertical padding for extreme ledger notes, vector rests, final double
  bar, measure numbers, cursor band, and per-note hit/miss/wrong/completed colours.
- **Continuous horizontal strip** — every sheet is one single line laid out left→right inside a
  horizontal `ScrollView`; the page does not scroll vertically. The strip auto-scrolls smoothly
  to keep the cursor note in view during stepping, metronome targets and playback.
- **Staff | Grand** view toggle (Grand is the default for two-hand pieces; the active-hand picker
  sits directly below it):
  - **Staff** — one hand on a single staff.
  - **Grand** — imported two-hand pieces shown as a standard piano grand staff (brace, clefs/time
    signatures on both staves, shared/aligned barlines, 50 pt gap, measure numbers once per
    system, beat-aligned notes, shorter hand padded with whole-measure rests).
  - **Lane** — piano-roll note view (`NoteLaneLayout`) remains available via the dev `--view lane`
    flag but is hidden from the main view picker.
- Rests are drawn as vector shapes because Apple Symbols lacks rest glyphs.

### Import and library
- **MusicXML** (`.musicxml`, `.xml`, `.mxl`) — native `XMLDocument` parser (`.mxl` unzipped and
  `META-INF/container.xml` rootfile followed). Splits each part by `<staff>` into right (treble)
  and left (bass) hand drills; keeps the first `<voice>` per staff; merges `<chord>` tones into
  chord events (all pitches preserved); ties become rest gaps; grace notes ignored; rests fill
  gaps; dotted values supported; `.mxl` supported. `<duration>` is the timing truth and
  `<type>`/`<dot>` the display preference, so triplets preserve exact beat positions via a
  duration override instead of dropping notes; 32nd/64th notes supported; a shorter first
  measure is kept as a pickup measure instead of being padded. Import diagnostics report omitted
  notes, unexpanded repeats, and pickup length.
- **MIDI** (`.mid`, `.midi`) — native SMF parser (formats 0/1, running status, variable-length
  deltas, tempo/time-signature/track-name meta, GM percussion ignored). Automatic hand split uses
  right/left name hints and mean pitch; a single stream falls back to a pitch split at C4. The
  **Settings → Import** lets you override MIDI hands (Auto / Split at C3 / C4 / C5), MIDI grid
  (Auto or 1/8, 1/16, 1/32, 1/64 quantization; 32nd/64th note values render with matching
  flags/rests), and MIDI pickup (Auto / Off / 0.5–2 beats). Changes persist and immediately
  re-parse imported MIDI files. **Leading silence is trimmed once for
  the whole piece** so hands keep their relative timing; a detected pickup shortens measure 1
  (narrow anacrusis bar) so later barlines stay on the downbeats. Simultaneous notes become chord
  events; durations snap to representable (dotted) values; sharps-only spelling. The header shows
  import diagnostics (tracks/PPQ, hand mapping, kept/total notes, pickup, grid, warnings).
  - Checked against a real 1,242-note Chopin Nocturne Op.9 No.2 MIDI: **1,236 notes preserved**
    (left hand 771/771; right hand 465/471 — the remaining 6 are same-pitch collisions inside one
    sixteenth slot). Compared with a Kunst der Fuge edition (771 identical left-hand notes, 527
    right-hand notes with extra ornaments, 536 tempo events) to confirm the file itself is clean.
- **Library** — imported files are copied to
  `~/Library/Application Support/Piano Man/Imported` and re-parsed on launch. Each imported piece
  is **one sidebar row**; a **Right hand | Left hand** picker in the detail bar switches hands
  (sidebar selection stays on the piece row). Right-click a piece row to **Rename…** it (the
  custom name is persisted and applied to its hand drills) or **Delete from Library**, which
  removes the stored copy and its saved progress; your original file elsewhere is untouched.
- **Find Music menu** — **Import Score…** (⌘I) plus links opening in the browser, grouped into
  Classical MIDI, Contemporary & General MIDI, and Scores & MusicXML.

### Input, MIDI and sound
- **CoreMIDI input** — every connected source is opened via CoreMIDI; device hot-plug refresh;
  incremental running-status MIDI byte parser; per-source held-note tracking.
- **MIDI output** — hints and playback are echoed to every connected destination (so notes can
  sound through the piano itself).
- **On-screen keyboard** — a fixed full 88-key layout (A0–C8) with note names, pressed keys and
  red wrong-note highlights spans the full width below the score. A next-note indicator sits
  beside the sheet (80% sheet / 20% indicator), matching the sheet's height and vertically
  centering its contents. Computer-keyboard note input is no longer active.
- **Keyboard shortcuts** — **Space** toggles Listen/Stop, **R** resets the practice pointer
  (ignored while file picker/alerts have focus), **← →** browse notes, letter keys play notes.
- **Sound** — `AVAudioEngine` + `AVAudioUnitSampler` using the macOS General MIDI DLS bank
  (`gs_instruments.dls`, program 0 piano); metronome clicks scheduled sample-accurately against
  host time with `AVAudioPlayerNode`; output latency fed back into Tempo mode.

### Curriculum
- 12 built-in drills in 3 chapters (right hand C position, left hand C position in bass clef,
  rhythm and 3/4) — see §6.

### Build and tests
- SwiftPM package (`PianoManCore`, `PianoManMedia`, `PianoMan`) + `scripts/bundle.sh`; no Xcode
  needed. 65 Swift Testing tests cover layout, drills, parsers, judging, playback, progress and
  import-store behaviour.

### Requested changes delivered
- Find Music menu with links to Piano MIDI, Kunst der Fuge, Classical Archives, Mutopia, BitMidi,
  MIDIWorld, FreeMIDI, MuseScore, OpenScore and IMSLP.
- Play/Listen button for imported MIDI and all drills, later extended with **Space** toggle and
  **Both hands** playback.
- Grand-staff view and chord support so Chopin-style MIDI files no longer lose notes; shared-origin
  trimming keeps both hands aligned.
- Continuous horizontal sheet with cursor auto-scroll instead of one long vertical page.
- Imported pieces grouped as one sidebar row with a hand picker; right-click rename/delete.
- Full 88-key fixed keyboard, score/next-note 80/20 split, and equal-height statistics cards.
- Chords preserved through import, rendering, playback, Step mode and Tempo mode; non-ASCII file
  names no longer collide in piece ids.

## Quick start (no Xcode needed)

```sh
swift test                              # core model + layout tests (Swift Testing)
swift run PianoMan                      # dev run
./scripts/bundle.sh && open "build/Piano Man.app"
# (bundle.sh copies design/AppIcon.icns; source artwork: design/AppIcon-source.png)

# render the sheet to a PNG without opening a window (dev aid)
swift run PianoMan --snapshot /tmp/sheet.png [--width 900] [--drill 1] [--cursor 4]

# dev launch flags: open straight into tempo mode / start the count-in
open "build/Piano Man.app" --args --mode tempo --bpm 120 --start-tempo

# dev launch flags: import a MusicXML or MIDI file on launch (also copies it
# into the imported library; or use the "Import Score…" button in the sidebar),
# and optionally open the note-lane view
open "build/Piano Man.app" --args --import "$PWD/Examples/ode-to-joy.musicxml"
open "build/Piano Man.app" --args --import /path/to/piece.mid --view lane
open "build/Piano Man.app" --args --import "$PWD/chopin_nocturne_op9_n2.mid" --view grand
```

Controls in the running app:

```
Space            Listen / Stop
R                Reset practice pointer
← →              browse notes (prev/next)
⌘I               Import Score…
```

The sidebar has built-in chapters plus **Imported music** (one row per imported piece; right-click
→ Delete from Library). The detail bar has hand (Right/Left), view (Staff/Grand/Lane) and mode
(Step/Tempo) pickers.

---

## 1. Feasibility

Feasible. The risk is concentrated in one place — recognizing live audio — and that risk can be
avoided almost entirely by using MIDI.

| Piece | Difficulty | Approach |
| --- | --- | --- |
| Render notation + cursor | Main build cost in a native app | Custom Swift renderer for a MusicXML subset + generated drills |
| Recognize played notes | **Risk area** | CoreMIDI first (exact); microphone as fallback |
| Judge & advance | Straightforward | Compare detected events against score events with tolerances |
| Curriculum content | Time, not risk | Author drills; use public-domain repertoire |

### Note recognition: MIDI vs microphone

- **MIDI (preferred):** exact pitches, velocity, timing, sustain pedal (CC64), ~ms latency. A
  digital piano with USB-MIDI makes recognition a non-problem.
- **Microphone (fallback for acoustic pianos):**
  - Single notes / one hand: reliable with monophonic pitch detection (YIN / autocorrelation /
    SwiftF0) on an `AVAudioEngine` input tap using Accelerate (vDSP).
  - Two hands / chords: open-ended polyphonic transcription is research-grade (Basic Pitch gets
    close but is slow and makes octave/harmonic errors).
  - **Key trick:** the app knows the expected notes for the current bar, so don't transcribe —
    do *constrained detection*: score spectral templates only over the candidate pitches. Much
    more robust; also needs latency calibration (~50–200 ms).

---

## 2. Hardware

**Casio CDP-S110** (planned purchase):

- 88 weighted, scaled hammer-action keys — right choice for building real technique.
- USB Type-B port, class-compliant MIDI — works on macOS with no drivers, visible to
  CoreMIDI. Needs a **USB-A→USB-B (printer) cable**; not usually in the box. Use a USB-C→USB-B
  cable or hub if the Mac has no USB-A.
- Bundled sustain pedal (basic on/off switch) sends CC64 over USB — enough for sustain judging.
- No Bluetooth on the S110 (irrelevant; wired MIDI is lower latency anyway). Verify at purchase.
- Modest speakers/tones — plan on headphones and the app's own playback.
- **USB is MIDI-only; connecting it does not mute or replace the piano's sound.** The internal
  speakers and headphone jack keep working. The Mac receives note/velocity/pedal data and no audio,
  so it cannot record the piano's sound over USB (that is what mic mode is for).
- **MIDI is bidirectional:** the app can also *send* notes to the Casio, so demos, count-ins and
  backing tracks can sound through the piano itself while your playing comes back to the Mac.
- Practical setup: headphones or speakers on the Casio, app UI on the MacBook, one USB cable.

### Cables to buy (Amazon Japan links)

The CDP-S110's USB port is **USB Type-B** (the square printer-style port); MacBooks use **USB-C**.
A single 2 m USB-C→USB-B cable is the cleanest setup — no adapter needed.

| What | Product | Link | Price* |
| --- | --- | --- | --- |
| **Recommended — one cable** | Elecom USB-C to USB-B, 2.0 m, USB 2.0 certified (`U2C-CB20NBK`) | <https://www.amazon.co.jp/dp/B0197AP69I> | ¥1,236 |
| Alternative cable | UGREEN USB-B to USB-C, 2 m | <https://www.amazon.co.jp/dp/B086ZGKYH8> | ¥1,299 |
| USB-A→USB-B cable, 2 m (only for the adapter setup) | Elecom USB 2.0 A-male to B-male (`U2C-BN20BK`) | <https://www.amazon.co.jp/dp/B00OPIFZ9O> | ¥588 |
| USB-C male → USB-A female adapter | Amazon Basics USB-C (male) – USB-A (female), USB-IF certified | <https://www.amazon.co.jp/dp/B01GGKYXVE> | ¥628 |
| Alternative adapter | Elecom USB(A female) – USB(C male) | <https://www.amazon.co.jp/dp/B01E33FLBW> | ¥1,061 |

*Prices were checked on Amazon.co.jp while writing this; check the current price and stock before
ordering. If you buy the recommended USB-C→USB-B cable you do **not** need an adapter — the
adapter row is only for reusing a standard USB-A→USB-B cable with a USB-C Mac. USB 2.0 is plenty
(MIDI data is tiny); don't pay extra for USB 3.x. While the cable is on its way, you can already
practise with the computer-keyboard simulator below.

The app must also be usable **before the piano arrives** via a computer-keyboard simulator
(`A W S E D F T G Y H U J` → C4…B4).

---

## 3. Platform: native macOS app

**Decision: fully native Swift app for the MacBook — no web wrapper, no Tauri, no WebView.**

| Layer | Technology |
| --- | --- |
| UI | SwiftUI (macOS 14+); notation drawn in `Canvas`/CoreGraphics; `ObservableObject` + `@StateObject` (CLT SDK lacks the SwiftUI macro plugin) |
| Notation | Custom Swift layout engine + renderer; Staff, Grand staff and Note-lane views |
| MIDI in/out | CoreMIDI (`MIDIClientCreate`/`MIDIInputPortCreate` with C callbacks) + custom MIDI byte parser |
| Sound | `AVAudioEngine` + `AVAudioUnitSampler`; system GM DLS bank (`gs_instruments.dls`, piano program 0) |
| Metronome / playback | `AVAudioPlayerNode` host-time scheduled clicks; timer-driven note playback in the model |
| Microphone | *(planned)* `AVAudioEngine` input tap + Accelerate/vDSP FFT; constrained detection |
| File formats | Foundation `XMLDocument` (MusicXML); custom SMF parser (MIDI); `ImportedMusicStore` copies into Application Support |
| Persistence | JSON at `~/Library/Application Support/Piano Man/progress.json` |
| Packaging | SwiftPM + `scripts/bundle.sh` → `build/Piano Man.app`; hand-written Info.plist (incl. `NSMicrophoneUsageDescription`); ad-hoc `codesign` |

### The one real cost: notation rendering

macOS has no built-in score renderer, so the app has its own layout engine and engraver.

- **Implemented subset:** single and grand staff, treble/bass clefs, time signatures (e.g. 3/4,
  12/8), key-signature-aware accidentals (♯/♭/♮ deduplicated per measure), whole through
  sixteenth note values with dots, stems/flags, ledger lines, stacked chord noteheads with chord
  stems, vector rests, final double bar, measure numbers, cursor band and per-note colours,
  continuous horizontal single-line layout with auto-scroll, grand-staff brace + aligned
  barlines, and the piano-roll note-lane view.
- **Not yet:** beams (sixteenths draw two flags instead), mid-score clef/key/time changes, slurs,
  ties drawn as symbols, tuplets, ornaments, fingering hints, dynamics, multi-voice independent
  durations, and multi-line page layout (single strip is intentional).
- **Escape hatches if full classical engraving is ever needed:** compile **Verovio** (C++,
  LGPL — check its MusicXML support) into an XCFramework and render its SVG; or embed a
  `WKWebView` *only for the score pane*. Both keep the app native, but neither is needed now.

### Build without Xcode

Only the Command Line Tools are installed, and that is enough — same convention as the other apps
in `~/Developer` (Quilt: SwiftPM + `scripts/bundle.sh`; loom: `Makefile` + `swiftc`).

- `Package.swift` (swift-tools 6.0, `.macOS(.v14)`), targets:
  - `PianoManCore` — model, drill definitions, MusicXML/MIDI parsers, judging engine (unit-testable)
  - `PianoManMedia` — CoreMIDI input/output, `AVAudioEngine` sampler, metronome (mic capture is planned)
  - `PianoMan` — SwiftUI executable (`@main` App; `NSPrincipalClass = NSApplication` in Info.plist)
- Tests with `swift test` (Swift Testing). On a CLT-only machine the Testing macro plugin lives at
  `/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing` and needs
  `.unsafeFlags(["-plugin-path", …])` in the test targets, as Quilt does.
- `./scripts/bundle.sh`:
  1. `swift build -c release --product PianoMan`
  2. assemble `build/Piano Man.app/Contents/{MacOS,Resources}`
  3. write `Info.plist`: bundle id, `LSMinimumSystemVersion 14.0`, `NSPrincipalClass NSApplication`,
     `LSApplicationCategoryType public.app-category.music`, **`NSMicrophoneUsageDescription`**,
     optional document types for `.musicxml`/`.mxl`/`.mid`
  4. copy any resource bundle into `Resources` (the sampler currently uses the system DLS bank)
  5. `codesign --force --sign - "build/Piano Man.app"` (ad-hoc), `codesign --verify --strict`
- `swift run PianoMan` for quick dev loops; `open "build/Piano Man.app"` for the real thing
  (mic TCC prompts behave best when launched as a bundle).
- `.gitignore`: `.build/`, `build/`, `.swiftpm/`, `.DS_Store`.

---

## 4. Music sources and file formats

### The model

Everything the app plays and judges is normalized to one internal **event list**:

```swift
ScoreNote { pitches: [Pitch]; value: NoteValue; dots: Int }   // empty pitches = rest
DrillNote { index; note: ScoreNote; measureIndex; beatInMeasure; globalBeat }
Drill     { id; title; detail; clef; keySignatureFifths; timeSignature;
            measures; notes; pieceID?; hand? }
```

`ScoreNote` carries a pitch list so chords are first-class. The **notation views** (Staff, Grand,
Lane), **StepPractice**, **TempoPractice** and **ScorePlayback** are all built from the same
`Drill`; importers just need to produce it. Imported hand drills from the same file share
`pieceID` and carry `hand` (`.right`/`.left`), which powers the Grand view, the hand picker and
Both-hands playback.

### MusicXML — best for *showing* sheet music

- Real notation: staves, clefs, key/time signatures, enharmonic spelling, ties, rests, voices,
  slurs, sometimes fingering and dynamics.
- Gives **left/right hand** cleanly (per staff) and supports per-note highlighting while rendering.
- Cons: less abundant than MIDI for every piece you might want; big files; repeats need expanding
  to performance order.
- **Implemented** in `MusicXMLImporter` (`XMLDocument`): reads `.musicxml`, `.xml` and `.mxl`
  (`.mxl` is unzipped and the `META-INF/container.xml` rootfile is used).
  - Each part is split by `<staff>`: a two-staff piano part becomes “Right hand” (treble) and
    “Left hand” (bass) drills; a single-staff part becomes one drill.
  - Only the first `<voice>` of each staff is kept; `<chord>` tones are merged into one chord
    event (all pitches preserved); grace notes are ignored; tied continuations become rest gaps so
    the note is expected once, at the tie start.
  - Gaps and under-filled measures are padded with rests; dotted note values are supported and
    rendered; accidentals are key-signature-aware (first per measure); unsupported durations
    (e.g. triplets) are approximated to the nearest standard value.
  - Not yet: mid-score clef/key/time changes, slurs, repeats expansion, C clefs, and
    hands-together notation/judging (each staff is still a separate drill — though **Play** can
    sound both hands together, and the **Grand** view shows them as one grand staff).
  - `ImportedMusicStore` copies valid files to `~/Library/Application Support/Piano Man/Imported`
    and re-parses them on launch; drill ids are `import-<filename>-<part>-s<staff>`.

### MIDI — best for *driving the engine*

- Abundant, tiny, trivial to parse. Exact note on/off, velocity, tempo map, time signature,
  pedal. Splits into early/late/velocity judgments.
- **But MIDI is a performance, not a score**: no clefs/staves, no spelling (61 is just `C#`), no
  beaming, ties, slurs, rests, fingering or bar lines. Reconstructing sheet music from MIDI
  (quantization, key detection, voice and staff separation) works for simple textures and gets
  ugly for dense classical music.
- Other pitfalls: human-performed timing jitter and rubato (must quantize and ignore performance
  timing), single-track files with both hands mixed, ornaments expanded into note runs, no
  fingering, varying quality/legality across MIDI archives.

**Implemented** in `MIDIFileParser` + `MIDIImporter`:
- Reads SMF formats 0 and 1 (ticks-per-quarter-note timing), running status, variable-length
  deltas, note on/off pairing (velocity-0 note-on = off), tempo, time-signature and key-signature
  meta events, track names; ignores GM percussion (channel 10). The key signature is rendered on
  the staff and drives flat/sharp spelling; the MIDI tempo becomes the drill's default BPM.
- **Hand split:** `.automatic` uses separate tracks/channels when there is more than one note
  stream — streams whose names contain right/left/treble/bass/RH/LH/upper/lower go to that hand,
  the rest are sorted by mean pitch (lower → left, higher → right). A single stream (or a stream
  with no usable side info) splits by pitch at middle C (60). **Settings → Import → MIDI hands**
  overrides this with `.pitch(48/60/72)`; the choice is persisted and re-parses imported MIDI files.
- **Quantization & chords:** onsets and durations round to `MIDIImportOptions.grid` (default
  0.25 beats = sixteenth note); leading silence is trimmed **once for the whole piece** so both
  hands share the same time origin (a left hand entering half a beat after a right-hand pickup
  stays at beat 0.5 instead of being shifted to beat 0); rests fill gaps and pad measures to the
  time signature. Simultaneous notes become **chord events** with all pitches preserved
  (durations are clamped at the next onset; same-pitch notes inside one grid slot merge). Notes get
  sharps-only spelling and durations snap to the nearest representable (dotted) value that fits.
  Drills are titled from the file name (`Midi Demo — Right hand` / `Left hand`, ids
  `import-midi-<name>-right` / `-left`).
  - Checked against a real 1,242-note Chopin Nocturne MIDI: **1,236 notes preserved** (left hand
    771/771; right hand 465/471, the remaining 6 being same-pitch notes colliding inside one
    sixteenth grid slot). A second edition from Kunst der Fuge (`nocturne_9_2_(c)unknown.mid`,
    5 tracks, 527 right-hand notes with extra ornaments, 536 tempo events) has the identical 771
    left-hand notes and the same 0.5-beat right-pickup / left-entry offset — confirming the
    source file has no missing bars, and that trimming silence piece-wide (not per hand) is what
    keeps the hands aligned.
- **Not yet:** format 2 / SMPTE timing, a UI for the quantization grid, exact grand-staff
  engraving, pickup-measure barline alignment, finer 32nd/triplet quantization of ornaments, or
  pairing a MIDI with a MusicXML of the same piece.

### Staff / Grand / Lane view

Sheets are laid out as one continuous horizontal line per piece and live in a horizontal
`ScrollView` (`HorizontalSheetStrip`); the page itself does not scroll vertically. Whenever the
cursor moves (arrow keys, Step advance, Tempo target, playback), the strip scrolls smoothly to
keep the highlighted note in view. Short drills fill the available width; long pieces extend to
the right so there is no dense multi-line page.

`Staff | Grand | Lane` in the detail bar switches between the engraved single staff, the paired
grand staff, and a piano-roll **note-lane view** (`NoteLaneLayout` + `NoteLaneView`): pitch rows
top-to-bottom (C rows labelled, black-key rows shaded), measure lines/numbers, note bars sized by
duration, with the same cursor highlight and tempo hit/miss colours. Useful for MIDI imports and
dense rhythms; staff view is still the default.

### Imported pieces in the sidebar

Each imported file is grouped into **one sidebar row** (title from the file/work title) rather
than a separate row per hand, matching how piano apps and method books treat a piece with an
optional hands-separate filter. Selecting the row opens the right hand (or the only hand); a
**Right hand | Left hand** segmented picker in the detail bar switches hands, and **Grand** view
shows both while **Both hands** plays both. The row shows a check when all hands are completed
(or `1/2` when only one is), the best Tempo percentage, and a tooltip listing the hands.
Right-click an imported piece row to **Rename…** (persisted across launches and applied to both
hand drills) or **Delete from Library**: deleting removes the app's stored copy (under
`Application Support/Piano Man/Imported`) and its saved progress; the original file on disk
elsewhere is untouched.

### ABC and JSON — best for *authoring drills*

- JSON for app-generated exercises (five-finger patterns, scales, rhythm drills).
- ABC notation (abcnotation.com) is plain-text and human-writable, but would need its own small
  parser/renderer in a native app — optional, low priority.

### Recommended import behavior

1. **File picker** accepting `.musicxml`, `.xml`, `.mxl`, `.mid`, `.midi` (implemented as “Import
   Score…”). Imported files live in the in-app library under Application Support/Piano Man/Imported.
2. **MusicXML (implemented)** → native parser to internal model + native renderer for display and
   events (hands come from staves).
3. **MIDI (implemented)** → parse events, quantize, **split hands** (tracks/channels or pitch,
   adjustable in the sidebar) and build right/left-hand drills (including chord events) rendered
   on the staff, grand staff or in the note-lane view. Practice tempo is chosen in Tempo mode (the
   MIDI tempo is shown in the detail line as `♩ = N`).
4. **Fingering** is not in MIDI. Hand-authored for drills; for repertoire rely on MusicXML
   fingerings when present, otherwise leave it out and add heuristics later (they are unreliable).
   For a beginner, this is a real reason to prefer a MusicXML source for a piece when one exists.

**Bottom line:** yes, support MIDI files — they are the *ideal* judging/sequencing input and let
you learn any free classical MIDI you find. But for proper sheet display and hands/fingering,
MusicXML (both normalize to the same event list) is the better companion format.

### Where to find free classical material

| Source | Format | Notes |
| --- | --- | --- |
| [**Piano MIDI**](https://www.piano-midi.de/) | MIDI, PDF | High-quality classical piano MIDI; public-domain repertoire |
| [**Kunst der Fuge**](https://www.kunstderfuge.com/) | MIDI | Large classical MIDI archive; quality and licensing vary — vet before using |
| [**Classical Archives**](https://www.classicalarchives.com/) | MIDI, streaming | Established classical catalogue; MIDI downloads may need an account |
| [**Mutopia Project**](https://www.mutopiaproject.org/) | PDF, MIDI, LilyPond source | Public-domain / CC editions; clean licensing |
| [**BitMidi**](https://bitmidi.com/) | MIDI | Free general/popular MIDI archive (film, games, pop, …); user-uploaded |
| [**MIDIWorld**](https://www.midiworld.com/) | MIDI | Classical, pop, rock and jazz MIDI files |
| [**FreeMIDI**](https://freemidi.org/) | MIDI | Contemporary/pop/rock MIDI files; licensing varies |
| [**MuseScore**](https://musescore.com/) | MusicXML, MIDI export | Huge catalogue of classical and contemporary arrangements; check each score's licence |
| [**OpenScore**](https://github.com/OpenScore) ([musescore.com/openscore](https://musescore.com/openscore)) | MusicXML | Public-domain scores, CC0 / CC-BY; good hand separation |
| [**IMSLP**](https://imslp.org/) | PDF | Public-domain editions; needs OMR (e.g. Audiveris) to become playable — error-prone |
| **PDMX dataset** | MusicXML (~250k) | Large public-domain MusicXML collection; noisy, filter before use |
| [**abcnotation.com**](https://abcnotation.com/) | ABC | Mostly folk/traditional; easy text authoring |
| **music21 corpus** (Bach chorales…) | Python objects/MIDI | Useful for testing algorithms |
| **MAESTRO / ASAP** | MIDI performances + alignments | Research datasets (non-commercial licences); good for stress-testing |

The app's **Find Music** menu opens these sites in your browser (grouped into Classical MIDI,
Contemporary & General MIDI, and Scores & MusicXML), plus **Import Score…** (⌘I). Imported files
are copied into the app's library, so downloads can be deleted afterwards.

Legal note: a public-domain *composition* does not make a modern *engraving or recording* public
domain. Personal use is one thing; if anything is ever shared, stick to CC0/PD/CC-BY sources.

---

## 5. Exercise engine

### Input

- **MIDI (CoreMIDI):** every connected source is opened; note-on/off with velocity and channel
  arrive as `NoteInputEvent`s. The device list refreshes on CoreMIDI setup notifications, so
  plugging the Casio in while the app is running works.
- **MIDI out:** the app can send notes to every connected destination — currently every key
  simulated on the computer keyboard is echoed to the piano, so you hear it through the Casio.
- **Computer-keyboard simulator:** `A W S E D F T G Y H U J K` = `C4 C♯4 D4 D♯4 E4 F4 F♯4 G4 G♯4
  A4 A♯4 B4 C5` (white keys `A S D F G H J K`). Held keys are shown on the on-screen keyboard.
- Both sources feed the same `NoteInputEvent` stream; a note held by MIDI and the simulator is
  tracked per source so releasing one does not clear the other.
- **Keyboard shortcuts:** `Space` toggles Play/Stop, `R` resets the practice pointer (the local
  key monitor ignores events from file-picker/alert windows), `←`/`→` browse the cursor, and
  mapped letters play simulator notes.

### Judging

- **Step mode (implemented):** the cursor waits on the expected note; playing it advances to the
  next note (last note → completed state). Wrong note → red cursor band, red key on the on-screen
  keyboard, "✗ Heard G4 — play C4" for ~1.6 s; the cursor stays put. "Hear it" plays the expected
  note (app sampler + any connected MIDI destination). "Restart" resets the drill; ← → browse
  manually (moving off the last note re-opens the drill). State lives in `StepPractice` in
  `PianoManCore`, unit-tested without UI/audio.
- **Sound:** `PianoSampler` uses `AVAudioEngine` + `AVAudioUnitSampler` with the system DLS bank;
  simulated keys and hints sound through the Mac, real Casio input relies on the piano's own
  sound, and any connected MIDI destination also receives hint notes.
- **Play / Listen (implemented):** **Space** toggles Play/Stop in both Practice and Timed-run modes, and **R** resets the practice pointer
  (ignored while a file picker or alert has focus), and the **Play** button in Step mode (and
  **Listen** in Tempo mode) plays every note of the current drill — including imported MusicXML and MIDI files — through the
  sampler and any connected MIDI destination at the Tempo-mode BPM (40–160, default 72). The cursor
  follows the sounding note and the readout shows `▶ Playing G4 · 150 BPM`; judging is paused while
  listening; **Stop** releases held notes immediately; natural completion returns Step mode to the
  first note (ready to practice). Changing drill/mode, restarting, starting a tempo run or moving
  the cursor stops playback. Timeline logic lives in `PianoManCore.ScorePlayback` (unit-tested).
- **Both hands listening (implemented):** imported MusicXML/MIDI hand drills carry a shared
  `pieceID` (and `hand` metadata), so the **Both hands** checkbox (shown when a piece has more than
  one hand; off by default so Play only sounds the selected hand) makes Play/Listen play every
  hand together in sync. The cursor follows the displayed hand's notes. Hand-split playback
  timelines are unit-tested; piece ids preserve non-ASCII filenames so different pieces never
  group together.
- **Grand staff view (implemented):** for a two-hand imported piece, the `Staff | Grand | Lane`
  toggle gains **Grand**: treble and bass are laid out as one paired system (like standard piano
  notation — brace on the left, clefs/time signatures on both staves, aligned barlines, measure
  numbers once per system, notes aligned by beat) on a single horizontal strip that scrolls with
  the cursor. `GrandStaffLayout` reuses the single-staff layout for each hand, pads the shorter
  hand with whole-measure rests, and vertically pairs the staves (50 pt gap); `GrandStaffSheet`
  draws both plus the brace and connected barlines. The cursor follows the selected hand;
  hands-together *judging* is still per hand (Step/Tempo modes practice one hand at a time).
- **Tempo mode (implemented):** one measure of count-in clicks, then the drill runs at the chosen
  BPM (40–160). Each note has a target time = count-in end + global beat × 60/BPM + latency offset;
  a played note within ±220 ms of a pending target with the same pitch is a hit (nearest pending
  target wins; error recorded signed). Anything else is an *extra* note; pending notes whose window
  passes become *missed*. The sheet updates live (hit = green, missed = red, upcoming = accent
  cursor), the feedback line shows timing ("on time" / "+18 ms late" / "−12 ms early") and extra
  notes flash the key red, and the finish line reports hits/total, accuracy, avg timing and
  late/early tendency. Latency compensation = device output latency (`AVAudioIONode
  presentationLatency`) + manual trim. Chords are supported: `ScoreNote` carries a pitch list;
  each chord tone is a target at the same time, and per-note status aggregates chord tones for the
  green/red display. In Step mode a chord requires all its pitches (any order or together), and
  playback sounds all chord tones and shows stacked noteheads.
- **Not yet for practice:** hands-together judging (Step/Tempo still judge the selected hand;
  **Grand** view and **Both hands** playback are available), loop a bar, show-note-names toggle,
  fingering hints, per-note stats/weak-spot review and spaced repetition, eighth-note beaming.

---

## 6. Curriculum for a complete beginner

The app should teach, not just grade. Short drills with pass criteria and spaced repetition.

### Implemented (step 5)

**Chapter 1 — Right hand in C position** (treble, C4–G4, 4/4)
- Five-finger walk — quarters, halves and a whole note
- Slow climb — half notes
- Steps and skips — intervals of a second and a third
- Rest and breathe — quarter and half rests
- C position review — mixed note values with a rest

**Chapter 2 — Left hand in C position** (bass clef, C3–G3, 4/4)
- Left hand walk — quarters, halves and a whole note
- Left hand slow climb — half notes
- Left hand steps and skips
- Left hand rests

**Chapter 3 — Rhythm and three-four**
- Three-four waltz — right hand, 3/4 time
- Three-four bass — left hand, 3/4 time
- Longer phrase — right hand, eight measures

Progress is saved per drill in `~/Library/Application Support/Piano Man/progress.json`:
`stepCompleted`, best tempo accuracy/hits/total, and `lastPracticed`. Built-in sidebar rows show a
green check and best tempo percentage; imported pieces show a per-piece summary (check when all
hands are completed, `1/2` when one is) and clear their progress when deleted from the library.

### Roadmap

1. Keyboard geography, find C, finger numbers, hand position (no notation yet)
2. ~~Right hand, treble clef C-position (C4–G4), quarter/half notes, 4/4~~ — done
3. ~~Left hand, bass clef C-position (C3–G3)~~ — done
4. Both hands, five-finger patterns, parallel and contrary motion (grand-staff *view* done;
   hands-together *judging* still needed)
5. Rhythm: clapping, eighth notes (needs beaming), rests, 3/4 (done), metronome work (done)
6. Note-reading flashcards and interval recognition (timed, gets faster)
7. Scales C/G/F, one octave → two, hands together; arpeggios; cadences
8. Technique: Hanon-style five-finger drills, legato/staccato, dynamics
9. Triads, I–IV–V, easy public-domain pieces (Ode to Joy, Minuet in G, …)
10. Open-ended playing; ear training later

Method books (Faber, Alfred, …) are copyrighted — author drills or use public-domain material.

---

## 7. MVP milestones

1. ~~SwiftPM package + `scripts/bundle.sh`; SwiftUI shell + native notation view; authored
   C-position drills with cursor~~ — **done** (`PianoManCore` + `PianoMan`; `PianoManMedia` comes
   with the MIDI/audio steps). Note: CLT-only builds cannot use the `@State` macro (the SDK's
   SwiftUI macro plugin is missing), so the UI uses `ObservableObject` + `@StateObject`.
2. ~~Input abstraction: computer-keyboard simulator + CoreMIDI listener (no piano needed to
   develop); route demo notes back out to the Casio~~ — **done** (`PianoManMedia.MIDIService`:
   CoreMIDI input port on all sources with running-status byte parser, device hot-plug refresh,
   output echo of simulator keys to every destination)
3. ~~Sound: AVAudioUnitSampler + SoundFont; step-mode judging, correct/wrong feedback, cursor
   advance~~ — **done** (`PianoManMedia.PianoSampler` loads the system
   `gs_instruments.dls` bank, GM program 0; `PianoManCore.StepPractice` is the pure judging state
   machine). Simulated keys and "Hear it" sound through the app; real MIDI input is not doubled.
4. ~~Tempo mode: metronome, latency calibration, ±220 ms tolerance, accuracy stats~~ — **done**
   (`PianoManCore.TempoPractice` timeline/judging state machine, unit-tested; `PianoSampler`
   schedules all clicks sample-accurately against host time via `AVAudioPlayerNode`; audio output
   latency is added automatically and a ±150 ms trim stepper is available; per-note statuses drive
   green/red noteheads; summary reports hits, accuracy, mean error and late/early tendency).
5. ~~Drill library + first curriculum chapters; progress saved locally~~ — **done** (12 drills in
   3 chapters; `DrillLibrary.chapters`; sidebar browser; `ProgressStore` JSON at
   `~/Library/Application Support/Piano Man/progress.json`; step completion and best tempo accuracy
   per drill; rests are drawn as vector shapes because Apple Symbols lacks rest glyphs).
6. ~~MusicXML import (native parser + renderer for the subset, event extraction)~~ — **done**
   (`MusicXMLImporter`, `.mxl` archive support, dotted notes, key-aware accidentals, per-staff
   hand extraction; sidebar import picker + `ImportedMusicStore`; `Examples/ode-to-joy.musicxml`).
7. ~~MIDI import (quantize, tempo, hand split, simplified staff / note-lane view)~~ — **done**
   (`MIDIFileParser` formats 0/1; `MIDIImporter` quantization, name-hint/mean-pitch track split and
   pitch split; sidebar “MIDI hands” picker persisted; `.mid`/`.midi` in `ImportedMusicStore`;
   `NoteLaneLayout` + `NoteLaneSheet`; later extended with chords, shared-origin trimming and the
   **Staff | Grand | Lane** toggle).
8. ~~Requested refinements after step 7~~ — **done**
   - **Find Music** menu: Import Score… (⌘I) + browser links to Piano MIDI, Kunst der Fuge,
     Classical Archives, Mutopia, BitMidi, MIDIWorld, FreeMIDI, MuseScore, OpenScore, IMSLP.
   - **Play / Listen** button + **Space** toggle; **Both hands** playback (off by default).
   - **Grand staff** view (brace, paired staves, aligned barlines) and continuous **horizontal
     strip** with cursor auto-scroll.
   - **Chords preserved** end to end (layout, rendering, playback, Step/Tempo judging); Chopin
     Nocturne 1,236/1,242 notes preserved instead of 783.
   - One **sidebar row per imported piece** with Right/Left hand picker; right-click **Delete
     from Library**.
   - Bug fixes: piece-wide silence trim keeps hands aligned (right pickup / left entry 0.5 beat),
     non-ASCII filenames keep distinct piece ids, rest glyphs drawn as vectors.
9. Microphone fallback (planned): monophonic first, then constrained candidate-template detection.
10. Polish (planned): stats, weak spots, SRS, app icon/entitlements, beams/fingering/key-signature
    symbols, hands-together judging.

## 8. Remaining work / known limitations

- **Microphone fallback** is not implemented yet (MIDI input works; system DLS piano plays
  simulator/hints/backups).
- **Hands-together judging:** Step and Tempo modes still judge one hand at a time; the Grand view
  shows both hands and Both-hands playback sounds both. A combined judge needs multi-staff
  matching (notes/chords from both hands).
- **MIDI timing:** fixed 0.25-beat (sixteenth) quantization; fast 32nd-note ornaments and rubato
  performances get approximated or grouped; pickup measures are not aligned to real barlines;
  the quantization grid is not yet user-configurable.
- **Engraving limits:** no beams (flags only), slurs/ties as symbols, tuplets, dynamics,
  fingering, mid-score clef/key/time changes, or multi-voice independent durations; single
  horizontal strip layout is intentional.
- **Fingering** is absent for imported repertoire (author for drills or add MusicXML/OMR data).
- **Mic + speakers feedback loop:** when the microphone fallback lands, monitor playback through
  headphones only.
- **Copyright:** public-domain compositions do not imply public-domain modern engravings or MIDI
  files; personal use only, prefer CC0/PD/CC-BY sources when sharing.
