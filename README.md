# Pianoman — a personal piano-learning app

An app for learning piano from scratch: it shows notation with a moving cursor, listens to what you
play, tells you whether you hit the right notes, and advances the sheet. Built to be used at a
**Casio CDP-S110** (88 weighted keys, USB-MIDI) and to support **classical repertoire from freely
available MIDI/MusicXML sources**.

> Status: **step 7 done** — steps 1–6 plus MIDI import and a note-lane view: a native Standard MIDI
> File parser (formats 0/1, running status, running-length deltas, tempo/time-signature meta),
> quantization, two-hand splitting (tracks/channels with name hints and mean-pitch grouping, or a
> pitch split adjustable in the sidebar: Auto / C3 / C4 / C5), importer for `.mid`/`.midi` copied
> into the imported library, a Staff | Lane view toggle with a piano-roll note view, and a
> **Play** button that plays the whole drill (built-in or imported) at the Tempo-mode BPM with the
> cursor following along. Imported two-hand pieces get a **Both hands** checkbox (off by default)
> to play both hands together, and a **Grand** view that shows treble + bass as one grand staff
> with brace and shared barlines. Sheets are a single continuous **horizontal strip** that
> auto-scrolls with the cursor (no long vertical page), and each imported piece is **one sidebar
> item** with a Right hand / Left hand picker in the header. Chords are preserved end to end
> (import, layout/rendering, playback, Step and Tempo judging). Sample scores:
> `Examples/ode-to-joy.musicxml`. The microphone fallback is still to come.

## Quick start (no Xcode needed)

```sh
swift test                              # core model + layout tests (Swift Testing)
swift run Pianoman                      # dev run
./scripts/bundle.sh && open build/Pianoman.app

# render the sheet to a PNG without opening a window (dev aid)
swift run Pianoman --snapshot /tmp/sheet.png [--width 900] [--drill 1] [--cursor 4]

# dev launch flags: open straight into tempo mode / start the count-in
open build/Pianoman.app --args --mode tempo --bpm 120 --start-tempo

# dev launch flags: import a MusicXML or MIDI file on launch (also copies it
# into the imported library; or use the "Import Score…" button in the sidebar),
# and optionally open the note-lane view
open build/Pianoman.app --args --import "$PWD/Examples/ode-to-joy.musicxml"
open build/Pianoman.app --args --import /path/to/piece.mid --view lane
```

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

The app must also be usable **before the piano arrives** via a computer-keyboard simulator
(`A W S E D F T G Y H U J` → C4…B4).

---

## 3. Platform: native macOS app

**Decision: fully native Swift app for the MacBook — no web wrapper, no Tauri, no WebView.**

| Layer | Technology |
| --- | --- |
| UI | SwiftUI (macOS 14+); notation drawn in a `Canvas` / CoreGraphics view |
| Notation | Custom Swift engraver/renderer for a **MusicXML subset** + generated drills |
| MIDI in/out | CoreMIDI (`MIDIInputPortCreateWithProtocol`, MIDI 1.0 UMP) or the `MIDIKit` SPM package |
| Sound | `AVAudioEngine` + `AVAudioUnitSampler` with a bundled freely licensed SoundFont |
| Playback / backing | `AVAudioSequencer` or scheduled `AVAudioPlayerNode` buffers; demos can also be sent as MIDI to the Casio |
| Microphone | `AVAudioEngine` input tap + Accelerate (vDSP) FFT; constrained detection |
| MusicXML / MIDI files | `XMLDocument`/`XMLParser` → internal model; small SMF parser (or MIDIKit) |
| Persistence | SwiftData or SQLite for progress/stats; JSON for drill definitions |
| Packaging | SwiftPM executable + `scripts/bundle.sh` → `build/Pianoman.app`; Info.plist with `NSMicrophoneUsageDescription`; ad-hoc `codesign` |

### The one real cost: notation rendering

macOS has no built-in score renderer, so a pure native app needs its own. Keep the scope tight:

- **MVP engraver subset:** single and grand staff, treble/bass clef, key and time signatures,
  noteheads/dots/accidentals, stems, beams (eighth/sixteenth), rests, simple ties, chords (single
  voice per staff), cursor and per-note highlight/colour. That is enough for every drill and for
  beginner-level repertoire extracted bar-by-bar from MusicXML.
- **Not initially:** slurs, ornaments, cross-staff beaming, tuplets, multi-voice piano textures,
  automatic line breaking for dense scores.
- **Escape hatches if full classical engraving is ever needed:** compile **Verovio** (C++,
  LGPL — check its MusicXML support) into an XCFramework and render its SVG; or embed a
  `WKWebView` *only for the score pane*. Both keep the app itself native — but neither is needed
  for the MVP.

### Build without Xcode

Only the Command Line Tools are installed, and that is enough — same convention as the other apps
in `~/Developer` (Quilt: SwiftPM + `scripts/bundle.sh`; loom: `Makefile` + `swiftc`).

- `Package.swift` (swift-tools 6.0, `.macOS(.v14)`), targets:
  - `PianomanCore` — model, drill definitions, MusicXML/MIDI parsers, judging engine (unit-testable)
  - `PianomanMedia` — CoreMIDI, `AVAudioEngine`/sampler, mic capture + detection
  - `Pianoman` — SwiftUI executable (`@main` App; `NSPrincipalClass = NSApplication` in Info.plist)
- Tests with `swift test` (Swift Testing). On a CLT-only machine the Testing macro plugin lives at
  `/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing` and needs
  `.unsafeFlags(["-plugin-path", …])` in the test targets, as Quilt does.
- `./scripts/bundle.sh`:
  1. `swift build -c release --product Pianoman`
  2. assemble `build/Pianoman.app/Contents/{MacOS,Resources}`
  3. write `Info.plist`: bundle id, `LSMinimumSystemVersion 14.0`, `NSPrincipalClass NSApplication`,
     `LSApplicationCategoryType public.app-category.music`, **`NSMicrophoneUsageDescription`**,
     optional document types for `.musicxml`/`.mxl`/`.mid`
  4. copy the SoundFont (and any asset bundle) into `Resources`
  5. `codesign --force --sign - build/Pianoman.app` (ad-hoc), `codesign --verify --strict`
- `swift run Pianoman` for quick dev loops; `open build/Pianoman.app` for the real thing
  (mic TCC prompts behave best when launched as a bundle).
- `.gitignore`: `.build/`, `build/`, `.swiftpm/`, `.DS_Store`.

---

## 4. Music sources and file formats

### The model

Everything the app plays and judges is normalized to one internal **event list**:

```
event = { id, pitches[], startBeat, durationBeats, hand: 'L'|'R', finger?, staff?, sourceNoteRef? }
```

The **notation view** (what you see) and the **sequencer** (what is expected when) are both built
from this list. Imports just need to produce it.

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
  - Not yet: key-signature symbols at the start of the staff (accidentals are printed per
    measure instead), mid-score clef/key/time changes, slurs, repeats expansion, C clefs, and
    hands-together notation/judging (each staff is still a separate drill — though **Play** can
    sound both hands together, and the **Grand** view shows them as one grand staff).
  - `ImportedMusicStore` copies valid files to `~/Library/Application Support/Pianoman/Imported`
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
  deltas, note on/off pairing (velocity-0 note-on = off), tempo and time-signature meta events,
  track names; ignores GM percussion (channel 10).
- **Hand split:** `.automatic` uses separate tracks/channels when there is more than one note
  stream — streams whose names contain right/left/treble/bass/RH/LH go to that hand, the rest are
  sorted by mean pitch (lower → left, higher → right). A single stream (or a stream with no usable
  side info) splits by pitch at middle C (60). The sidebar “MIDI hands” picker overrides this with
  `.pitch(48/60/72)`; the choice is persisted and re-parses imported MIDI files.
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
    sixteenth grid slot).
- **Not yet:** format 2 / SMPTE timing, a UI for the quantization grid, exact grand-staff
  engraving, pickup-measure alignment, or pairing a MIDI with a MusicXML of the same piece.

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
Right-click an imported piece row for **Delete from Library**: it removes the app's stored copy
(under `Application Support/Pianoman/Imported`) and its saved progress; the original file on disk
elsewhere is untouched.

### ABC and JSON — best for *authoring drills*

- JSON for app-generated exercises (five-finger patterns, scales, rhythm drills).
- ABC notation (abcnotation.com) is plain-text and human-writable, but would need its own small
  parser/renderer in a native app — optional, low priority.

### Recommended import behavior

1. **File picker** accepting `.musicxml`, `.xml`, `.mxl`, `.mid`, `.midi` (implemented as “Import
   Score…”). Imported files live in the in-app library under Application Support/Pianoman/Imported.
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

### Judging

- **Step mode (implemented):** the cursor waits on the expected note; playing it advances to the
  next note (last note → completed state). Wrong note → red cursor band, red key on the on-screen
  keyboard, "✗ Heard G4 — play C4" for ~1.6 s; the cursor stays put. "Hear it" plays the expected
  note (app sampler + any connected MIDI destination). "Restart" resets the drill; ← → browse
  manually (moving off the last note re-opens the drill). State lives in `StepPractice` in
  `PianomanCore`, unit-tested without UI/audio.
- **Sound:** `PianoSampler` uses `AVAudioEngine` + `AVAudioUnitSampler` with the system DLS bank;
  simulated keys and hints sound through the Mac, real Casio input relies on the piano's own
  sound, and any connected MIDI destination also receives hint notes.
- **Play / Listen (implemented):** **Space** toggles Play/Stop in both Step and Tempo modes
  (ignored while a file picker or alert has focus), and the **Play** button in Step mode (and
  **Listen** in Tempo mode) plays every note of the current drill — including imported MusicXML and MIDI files — through the
  sampler and any connected MIDI destination at the Tempo-mode BPM (40–160, default 72). The cursor
  follows the sounding note and the readout shows `▶ Playing G4 · 150 BPM`; judging is paused while
  listening; **Stop** releases held notes immediately; natural completion returns Step mode to the
  first note (ready to practice). Changing drill/mode, restarting, starting a tempo run or moving
  the cursor stops playback. Timeline logic lives in `PianomanCore.ScorePlayback` (unit-tested).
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
- **Hands separately / together**, slow tempo, loop a bar, show note names toggle, fingering hints,
  count-in.
- Error classes tracked per note: wrong, missed, extra, late, early → weak-spot review and spaced
  repetition.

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

Progress is saved per drill in `~/Library/Application Support/Pianoman/progress.json`:
`stepCompleted`, best tempo accuracy/hits/total, and `lastPracticed`. The sidebar shows a green
check for completed step-mode drills and the best tempo percentage; the drill header repeats them
as chips.

### Roadmap

1. Keyboard geography, find C, finger numbers, hand position (no notation yet)
2. ~~Right hand, treble clef C-position (C4–G4), quarter/half notes, 4/4~~ — done
3. ~~Left hand, bass clef C-position (C3–G3)~~ — done
4. Both hands, five-finger patterns, parallel and contrary motion (needs grand-staff support)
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
   C-position drills with cursor~~ — **done** (`PianomanCore` + `Pianoman`; `PianomanMedia` comes
   with the MIDI/audio steps). Note: CLT-only builds cannot use the `@State` macro (the SDK's
   SwiftUI macro plugin is missing), so the UI uses `ObservableObject` + `@StateObject`.
2. ~~Input abstraction: computer-keyboard simulator + CoreMIDI listener (no piano needed to
   develop); route demo notes back out to the Casio~~ — **done** (`PianomanMedia.MIDIService`:
   CoreMIDI input port on all sources with running-status byte parser, device hot-plug refresh,
   output echo of simulator keys to every destination)
3. ~~Sound: AVAudioUnitSampler + SoundFont; step-mode judging, correct/wrong feedback, cursor
   advance~~ — **done** (`PianomanMedia.PianoSampler` loads the system
   `gs_instruments.dls` bank, GM program 0; `PianomanCore.StepPractice` is the pure judging state
   machine). Simulated keys and "Hear it" sound through the app; real MIDI input is not doubled.
4. ~~Tempo mode: metronome, latency calibration, ±220 ms tolerance, accuracy stats~~ — **done**
   (`PianomanCore.TempoPractice` timeline/judging state machine, unit-tested; `PianoSampler`
   schedules all clicks sample-accurately against host time via `AVAudioPlayerNode`; audio output
   latency is added automatically and a ±150 ms trim stepper is available; per-note statuses drive
   green/red noteheads; summary reports hits, accuracy, mean error and late/early tendency).
5. ~~Drill library + first curriculum chapters; progress saved locally~~ — **done** (12 drills in
   3 chapters; `DrillLibrary.chapters`; sidebar browser; `ProgressStore` JSON at
   `~/Library/Application Support/Pianoman/progress.json`; step completion and best tempo accuracy
   per drill; rests are drawn as vector shapes because Apple Symbols lacks rest glyphs).
6. ~~MusicXML import (native parser + renderer for the subset, event extraction)~~ — **done**
   (`MusicXMLImporter`, `.mxl` archive support, dotted notes, key-aware accidentals, per-staff
   hand extraction; sidebar import picker + `ImportedMusicStore`; `Examples/ode-to-joy.musicxml`).
7. ~~MIDI import (quantize, tempo, hand split, simplified staff / note-lane view)~~ — **done**
   (`MIDIFileParser` formats 0/1; `MIDIImporter` quantization, name-hint/mean-pitch track split and
   pitch split; sidebar “MIDI hands” picker persisted; `.mid`/`.midi` in `ImportedMusicStore`;
   `NoteLaneLayout` + `NoteLaneSheet` with Staff | Lane toggle).
8. Microphone fallback: monophonic first, then constrained candidate-template detection
9. Polish: stats, weak spots, SRS, app icon/entitlements

## 8. Open questions / risks

- MIDI-to-staff quality for polyphonic classical pieces (pair with MusicXML to sidestep).
- Hand-split heuristics for single-track MIDIs (allow manual correction).
- Fingering generation for arbitrary repertoire (out of scope initially; source from MusicXML or omit).
- Latency calibration and rhythm tolerance tuning for microphone input.
- Mic + speakers feedback loop: if using mic, monitor playback through headphones only.
