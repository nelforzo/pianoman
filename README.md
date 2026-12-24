# Pianoman — a personal piano-learning app

An app for learning piano from scratch: it shows notation with a moving cursor, listens to what you
play, tells you whether you hit the right notes, and advances the sheet. Built to be used at a
**Casio CDP-S110** (88 weighted keys, USB-MIDI) and to support **classical repertoire from freely
available MIDI/MusicXML sources**.

> Status: design notes / pre-MVP. Nothing implemented yet.

---

## 1. Feasibility

Feasible. The risk is concentrated in one place — recognizing live audio — and that risk can be
avoided almost entirely by using MIDI.

| Piece | Difficulty | Approach |
| --- | --- | --- |
| Render notation + cursor | Solved | VexFlow (generated drills) / OpenSheetMusicDisplay (MusicXML) |
| Recognize played notes | **Risk area** | Web MIDI first (exact); microphone as fallback |
| Judge & advance | Straightforward | Compare detected events against score events with tolerances |
| Curriculum content | Time, not risk | Author drills; use public-domain repertoire |

### Note recognition: MIDI vs microphone

- **MIDI (preferred):** exact pitches, velocity, timing, sustain pedal (CC64), ~ms latency. A
  digital piano with USB-MIDI makes recognition a non-problem.
- **Microphone (fallback for acoustic pianos):**
  - Single notes / one hand: reliable with monophonic pitch detection (YIN, CREPE, SwiftF0) in an
    AudioWorklet.
  - Two hands / chords: open-ended polyphonic transcription is research-grade (Basic Pitch gets
    close but is slow and makes octave/harmonic errors).
  - **Key trick:** the app knows the expected notes for the current bar, so don't transcribe —
    do *constrained detection*: score spectral templates only over the candidate pitches. Much
    more robust; also needs latency calibration (~50–200 ms).

---

## 2. Hardware

**Casio CDP-S110** (planned purchase):

- 88 weighted, scaled hammer-action keys — right choice for building real technique.
- USB Type-B port, class-compliant MIDI — works on macOS with no drivers, visible to Web MIDI and
  `CoreMIDI`. Needs a **USB-A→USB-B (printer) cable**; not usually in the box. Use a USB-C→USB-B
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

## 3. Platform: web core, wrapped as a Mac app

**Target: MacBook only (no iPad).** The functionality is identical in a browser and a native shell, so
the decision is about packaging and effort.

- The notation ecosystem (OSMD, VexFlow, abcjs) is JavaScript; native macOS has no score
  renderer. A fully native Swift app would have to build its own engraver or embed a web view
  anyway.
- Web MIDI, Web Audio, `getUserMedia` + AudioWorklet cover everything needed on macOS in
  Chrome/Edge (Safari's Web MIDI support is the weak spot).
- **Plan:** develop and use it in Chrome on the MacBook first; then wrap the same UI with
  **Tauri** for a real double-clickable `.app` (small bundle; Rust side can use CoreMIDI via
  `midir` and CoreAudio via `cpal` if Web MIDI/Web Audio is ever limiting).
- Full SwiftUI + AVAudioEngine + CoreMIDI is the alternative if the no-browser feel matters more
  than development time — costs weeks on notation before the first playable drill, and is not
  needed for the learning goal.

Stack: Vite + TypeScript + React, VexFlow + OSMD, `@tonejs/midi`, Web MIDI API, AudioWorklet;
Tauri wrapper after the MVP.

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
- Load with OSMD (`.musicxml`, `.xml`, `.mxl`); walk its parsed `MusicSheet` model to derive events.

### MIDI — best for *driving the engine*

- Abundant, tiny, trivial to parse (`@tonejs/midi`). Exact note on/off, velocity, tempo map,
  time signature, pedal. Splits into early/late/velocity judgments.
- **But MIDI is a performance, not a score**: no clefs/staves, no spelling (61 is just `C#`), no
  beaming, ties, slurs, rests, fingering or bar lines. Reconstructing sheet music from MIDI
  (quantization, key detection, voice and staff separation) works for simple textures and gets
  ugly for dense classical music.
- Other pitfalls: human-performed timing jitter and rubato (must quantize and ignore performance
  timing), single-track files with both hands mixed, ornaments expanded into note runs, no
  fingering, varying quality/legality across MIDI archives.

### ABC and JSON — best for *authoring drills*

- JSON for app-generated exercises (five-finger patterns, scales, rhythm drills).
- ABC notation (abcjs, abcnotation.com) is plain-text, human-writable, renders and has a cursor —
  optional lightweight authoring path.

### Recommended import behavior

1. **File picker / drag-and-drop** accepting `.musicxml`, `.xml`, `.mxl`, `.mid`, `.midi`, `.abc`,
   `.json`. Keep an in-app library (IndexedDB; optionally File System Access API pointing at a local
   scores folder).
2. **MusicXML** → OSMD for display; traverse the parsed score for events (hands come from staves).
3. **MIDI** → parse events, choose a practice tempo, quantize to 1/8 or 1/16, **split hands**:
   - use track/channel separation if present;
   - otherwise fall back to a pitch split around C4 and let the user adjust.
   - Display options: simplified staff from the quantized events (VexFlow), a note-lane view when
     polyphony is too dense to engrave usefully, or pair with a MusicXML of the same piece.
4. **Fingering** is not in MIDI. Hand-authored for drills; for repertoire rely on MusicXML
   fingerings when present, otherwise leave it out and add heuristics later (they are unreliable).
   For a beginner, this is a real reason to prefer a MusicXML source for a piece when one exists.

**Bottom line:** yes, support MIDI files — they are the *ideal* judging/sequencing input and let
you learn any free classical MIDI you find. But for proper sheet display and hands/fingering,
MusicXML (both normalize to the same event list) is the better companion format.

### Where to find free classical material

| Source | Format | Notes |
| --- | --- | --- |
| **Mutopia Project** (mutopiaproject.org) | PDF, MIDI, LilyPond source | Public-domain / CC editions; clean licensing |
| **OpenScore** (musescore.com/openscore, github.com/OpenScore) | MusicXML | Public-domain scores, CC0 / CC-BY; good hand separation |
| **PDMX dataset** | MusicXML (~250k) | Large public-domain MusicXML collection; noisy, filter before use |
| **IMSLP** | PDF | Public-domain editions; needs OMR (e.g. Audiveris) to become playable — error-prone |
| **MuseScore.com** | MusicXML export | Huge catalogue; check each score's licence; fine for personal use |
| **Kunst der Fuge / Classical MIDI archives** | MIDI | Performance-oriented MIDIs; quality and licensing vary — vet before using |
| **abcnotation.com** | ABC | Mostly folk/traditional; easy text authoring |
| **music21 corpus** (Bach chorales…) | Python objects/MIDI | Useful for testing algorithms |
| **MAESTRO / ASAP** | MIDI performances + alignments | Research datasets (non-commercial licences); good for stress-testing |

Legal note: a public-domain *composition* does not make a modern *engraving or recording* public
domain. Personal use is one thing; if anything is ever shared, stick to CC0/PD/CC-BY sources.

---

## 5. Exercise engine

Score events → judging:

- **Step mode (beginner default):** cursor waits until the expected note(s) are played, then
  advances. Wrong note → red highlight, stay. Timeout → hint (note name / key position).
  Chords match as an unordered pitch set within a window.
- **Tempo mode:** metronome or backing track runs; score pitch accuracy and timing with generous
  tolerances (~±200 ms) plus latency calibration; never stalls.
- **Hands separately / together**, slow tempo, loop a bar, show note names toggle, fingering hints,
  count-in.
- Error classes tracked per note: wrong, missed, extra, late, early → weak-spot review and spaced
  repetition.

---

## 6. Curriculum for a complete beginner

The app should teach, not just grade. Short drills with pass criteria and spaced repetition:

1. Keyboard geography, find C, finger numbers, hand position (no notation yet)
2. Right hand, treble clef C-position (C4–G4), quarter/half notes, 4/4
3. Left hand, bass clef C-position (C3–G3)
4. Both hands, five-finger patterns, parallel and contrary motion
5. Rhythm: clapping, eighth notes, rests, 3/4, metronome work
6. Note-reading flashcards and interval recognition (timed, gets faster)
7. Scales C/G/F, one octave → two, hands together; arpeggios; cadences
8. Technique: Hanon-style five-finger drills, legato/staccato, dynamics
9. Triads, I–IV–V, easy public-domain pieces (Ode to Joy, Minuet in G, …)
10. Open-ended playing; ear training later

Method books (Faber, Alfred, …) are copyrighted — author drills or use public-domain material.

---

## 7. MVP milestones

1. Vite + TS + React scaffold; render an authored C-position drill with VexFlow + cursor
   (dev/use target: Chrome on the MacBook; Tauri `.app` wrap after MVP)
2. Input abstraction: computer-keyboard simulator + Web MIDI listener (no piano needed to develop)
3. Step-mode judging, correct/wrong feedback, cursor advance; then tempo mode
4. Drill library + first curriculum chapters; progress saved locally
5. MusicXML import (OSMD display, event extraction)
6. MIDI import (quantize, tempo, hand split, simplified staff / note-lane view)
7. Microphone fallback: monophonic first, then constrained candidate-template detection
8. Polish: stats, weak spots, SRS, PWA install

## 8. Open questions / risks

- MIDI-to-staff quality for polyphonic classical pieces (pair with MusicXML to sidestep).
- Hand-split heuristics for single-track MIDIs (allow manual correction).
- Fingering generation for arbitrary repertoire (out of scope initially; source from MusicXML or omit).
- Latency calibration and rhythm tolerance tuning for microphone input.
- Mic + speakers feedback loop: if using mic, monitor playback through headphones only.
