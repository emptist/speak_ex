# Materials-driven lessons — design v1

> Status: **historical design record**. The dialogue pipeline described here
> was subsequently implemented. On 2026-12-14 the owner removed the two old
> `materials/001_greetings.json` and `materials/002_introductions.json`
> examples: they were not read by any runtime path, and those fake courses are
> no longer wanted. References below to the early JSON format are retained as
> history, not as a current loading path. The current text-only transfer path
> uses ETF; mobile discovery uses the real transcript/audio materials.

---

## What we're working with

```
assets/
  audio/          272 .mp3 files  — one per dialogue, whole-conversation clips
  transcripts/    272 .txt files  — 1:1 matched by filename stem (CAR0001.mp3 ↔ CAR0001.txt)
```

### Transcript format

```
D: What brings you in today?

P: I've been feeling nauseated for about nine days.

D: When did this start?

P: It's been over a week.
```

- Lines begin with `D:` (doctor) or `P:` (patient)
- Turns separated by blank line
- No translations — English only
- Some files have `\r\n` line endings

### Turn reality

Each `.txt` is 30–80 paired turns. Word counts range from **1** (`P: No.`) to **60+**.

**Trivial responses** to skip:

| Pattern | Examples |
|---|---|
| 1–2 word turns | `"No."`, `"Yeah."`, `"Mhm."`, `"Uh no."`, `"OK."` |
| Formulaic fillers | `"You're welcome."`, `"I see."` |
| Wh-questions from doctor | `"Any fevers?"`, `"Muscle aches?"` |

**Practice-worthy turns** have ≥ 3 content words and carry real clinical
meaning — both doctor's questions that require careful phrasing and patient's
answers that describe symptoms.

---

## User flow (two-level hierarchy — approved)

```
┌─ Launch ──────────────────────────────────────────────────┐
│                                                           │
│  Level 1: COURSE PICKER (first screen every launch)       │
│                                                           │
│  ┌─ Recorded Medical Dialogues ───────────────────────┐   │
│  │  ☑ GAS — Gastrointestinal     [42 lessons]         │   │
│  │  ☑ CAR — Cardiology           [38 lessons]         │   │
│  │  ☐ RES — Respiratory          [55 lessons]         │   │
│  │  ☐ MSK — Musculoskeletal      [52 lessons]         │   │
│  │  ☐ DER — Dermatology          [31 lessons]         │   │
│  │  ☐ GEN — General              [12 lessons]         │   │
│  └────────────────────────────────────────────────────┘   │
│  ┌─ Text Lessons ────────────────────────────────────┐   │
│  │  ☑ Everyday Greetings (demo)   [3 lessons]         │   │
│  │  ☑ Self Introductions (demo)   [3 lessons]        │   │
│  └────────────────────────────────────────────────────┘   │
│                                                           │
│  [Continue] →                                             │
└───────────────────────────────────────────────────────────┘
                    │
                    │ user picks ONE course
                    ▼
┌─ Level 2: LESSON PICKER ─────────────────────────────────┐
│                                                           │
│  Course: GAS — Gastrointestinal                           │
│                                                           │
│  ┌─────────────────────────────────────────────────┐     │
│  │  ▶ GAS0001 — Nausea and vomiting    [26 turns] │     │
│  │    audio: assets/audio/GAS0001.mp3              │     │
│  │                                                 │     │
│  │  □ GAS0002 — Abdominal pain         [31 turns] │     │
│  │  □ GAS0003 — Diarrhea               [22 turns] │     │
│  │  □ GAS0004 — GERD                   [28 turns] │     │
│  │  ... (42 total)                                 │     │
│  └─────────────────────────────────────────────────┘     │
│                                                           │
│  ← Back to courses                                        │
└───────────────────────────────────────────────────────────┘
                    │
                    │ user taps a lesson
                    ▼
┌─ Practice Loop (unchanged) ──────────────────────────────┐
│                                                           │
│  Coach controller takes over with selected Lesson.         │
│  Listen → Repeat → Score → Feedback → Next → LessonDone   │
│                                                           │
└───────────────────────────────────────────────────────────┘
```

### Hierarchy

```
Course          (e.g. "GAS — Gastrointestinal")
  └─ Lesson     (e.g. "GAS0001 — Nausea and vomiting")
       └─ Phrase  (one worthy turn, both D and P roles)
```

### Where demo lessons sit

Demo lessons (Greetings, Introductions) are **also Courses** — just text-based
ones. Same two-level picker flow. No special case. If `assets/` is empty,
only demo courses show. If both exist, everything merges into one picker.

---

## New domain model

### What changes

```
┌─ existing ───────────────────────────────────────────┐
│ content.gleam                                        │
│   Phrase(id, text, translation, language, audio?)   │
│   Lesson(id, title, phrases)                         │
│   Demo_lesson() → sample 3-phrase lesson             │
│                                                      │
│   → Lesson is flat: 1 lesson = N phrases              │
└──────────────────────────────────────────────────────┘
                        ↑
                        │
              we need this to support
                        │
┌─ NEW ──────────────────────────────────────────────────┐
│ material_loader.gleam (upgraded)                       │
│   load_courses_from_assets(path) → List(Course)        │
│                                                        │
│ transcript_parser.gleam (NEW)                          │
│   parse_dialogue(filename, transcript_text, audio_path) │
│     → Dialogue                                         │
│                                                        │
│ content.gleam (extends)                                │
│   Dialogue(id, category, turns, audio_source)          │
│   Turn(index, role, text, score_worthy?)               │
│     role: Doctor | Patient                             │
│     score_worthy: >= threshold words, not formulaic    │
│                                                        │
│   Course(id, title, category, dialogues)               │
│     category: Gas | Car | Res | Msk | Der | Gen        │
│                                                        │
│   Lesson = one dialogue flattened to Phrase[]          │
│     every score_worthy Turn → one Phrase               │
│     audio = whole Dialogue.mp3 (LocalPath)             │
└────────────────────────────────────────────────────────┘
```

### The bridge: Dialogue → Lesson

The coach controller and scoring engine **do not need to know about Dialogues**.
They keep working with `Lesson` / `Phrase` as they do today. The material
loader is the only place that knows how to convert:

```
Dialogue(RES0001, Res, [Turn(1, Doctor, "What brings you in today?", worthy=true),
                        Turn(2, Patient, "No, like I've been previously healthy...", worthy=true),
                        Turn(3, Doctor, "OK um did anything trigger this?", worthy=true),
                        Turn(4, Patient, "No.", worthy=false)])
                │
                │ filter: worthy == true
                │ map: Phrase(turn.index as id, turn.text, "", English, audio=LocalPath("audio/RES0001.mp3"))
                ▼
Lesson("RES0001", "RES0001", [
  Phrase("1", "What brings you in today?", "", English, Some(LocalPath("audio/RES0001.mp3"))),
  Phrase("2", "No, like I've been previously healthy...", "", English, Some(LocalPath("audio/RES0001.mp3"))),
  Phrase("3", "OK um did anything trigger this?", "", English, Some(LocalPath("audio/RES0001.mp3"))),
  // turn 4 (Patient: "No.") — SKIPPED
])
```

**Key insight**: every phrase in a dialogue-based lesson carries the **same**
audio source — the whole `.mp3`. The platform shell plays it once, and the
learner repeats each worthy turn. The phrase index tells the coach controller
where in the sequence we are, but the audio doesn't change between turns.

### How thresholding works

```gleam
pub fn is_worthy(text: String) -> Bool {
  let words = text |> string.words |> list.length
  words >= THRESHOLD
}

pub const THRESHOLD: Int = 3
```

- Tunable constant — easy to adjust later
- Formulaic detection (strip trailing punctuation, lowercase, match known
  patterns like `"you're welcome"`, `"i see"`) is a v2 concern
- v1 uses simple word-count threshold only

### Role filtering — both roles, no exclusion

You said "both". The model therefore turns **every worthy turn** from both D
and P into a Phrase. The role tag stays attached so future UI can show a 🎙
vs 🗣 icon, but the coach engine itself doesn't care.

---

## Material loader pipeline (upgraded)

```
assets/
  audio/*.mp3
  transcripts/*.txt
       │
       ▼  [platform shell — filesystem I/O]
ScanResult = #(List(#(stem, mp3_path, txt_path)), List(Error))
       │
       ▼  [material_loader.load_courses — pure Gleam]
  1. Sort stems alphabetically
  2. Group by category prefix → Course
     "GAS0001" | "GAS0002" | ... → Course("GAS", "Gastrointestinal", Gas, [...])
  3. For each stem:
     a. Read .txt → parse_dialogue → Dialogue
     b. Check mp3 exists for same stem (log warning if missing)
  4. Filter: worthy turns only
  5. Flatten Dialogue → Lesson for each (one Lesson per dialogue)
       │
       ▼
List(Course)
  Course.id = "GAS"
  Course.title = "Gastrointestinal"
  Course.dialogues = [Lesson("GAS0001", ...), Lesson("GAS0002", ...)]
```

### What the existing `material_loader` becomes

```gleam
// OLD: flat List(FileContents) → Result(List(Lesson), String)
// NEW:  List(AssetPair) → Result(List(Course), String)

pub type AssetPair {
  Pair(stem: String, transcript_path: String, audio_path: String)
}

pub fn load_courses(pairs: List(AssetPair)) -> Result(List(Course), String)
```

The old `load_lessons_from_files` stays too — the JSON lesson path (from our
earlier `materials/*.json`) is still valid for text-only courses. We just add
the dialogue-driven path.

### Two material formats, one loader

```
materials folder on disk
    │
    ├─ *.json  → parse as Lesson via existing wire.gleam          (text-only lessons)
    │
    └─ audio/*.mp3 + transcripts/*.txt  → parse as Dialogue         (recorded lessons)
                                           → flatten to Lesson[]
```

Both paths converge on `List(Lesson)`. The loader returns both — the UI
merges them into one course-selection list.

---

## What platform shells must do

Platform shells own filesystem I/O. The pure Gleam domain never looks at disk.

| Platform | How to scan assets/ |
|---|---|
| **plushie (desktop)** | `erlang:list_dir("assets/transcripts")` + `list_dir("assets/audio")` via FFI |
| **mob (iOS)** | `FileManager` enumerate resource bundle for `.txt` and `.mp3` |
| **mob (Android)** | `AssetManager.list("assets/transcripts")` / `.mp3` |

The shell constructs `List(AssetPair)` and hands it to
`material_loader.load_courses()`.

---

## Files to create or change

### New files (domain)

| File | Purpose | Tests |
|---|---|---|
| `src/speak_engl/transcript_parser.gleam` | Parse `D:` / `P:` lines from text into `List(Turn)`, detect worthy turns, handle `\r\n` | Parse GAS0001 sample, worthy detection threshold, empty/invalid input |
| `src/speak_engl/material_loader.gleam` (upgrade) | Add `load_courses(List(AssetPair))` alongside existing `load_lessons_from_files` | Category grouping, missing mp3 warning, mixed worthy/unworthy |
| `src/speak_engl/content.gleam` (extend) | Add `Course`, `Dialogue`, `Turn`, `Role` types | Dialogue round-trip, Course grouping |

### Changed files (minor)

| File | Change |
|---|---|
| `src/speak_engl/coach_controller.gleam` | No change — still consumes `Lesson` |
| `src/speak_engl/ui_command.gleam` | No change — `PlayAudio` already covers whole-dialogue playback |
| `src/speak_engl/wire.gleam` | (v2 already done) |

### Platform shells

| Shell | Task |
|---|---|
| plushie | Add folder scan + AssetPair construction |
| mob | Add folder scan + AssetPair construction |

---

## What this does NOT solve (v2 concerns)

Out of scope for the first pass:

1. **Turn-by-turn audio splitting** — v1 plays the whole .mp3 clip for every
   phrase in the dialogue. Future: segment the .mp3 per-turn via silence
   detection or timestamps, so each phrase has its own audio reference.

2. **Formulaic response detection** — v1 uses word count only. Future:
   match against known trivial-phrase dictionary (`"you're welcome"`,
   `"i see"`, etc.).

3. **Dialogue audio sync with transcript positions** — v1 just plays the
   whole clip. Future: seek to specific position so the learner hears only
   their practice turn before repeating.

4. **Translation layer** — transcripts have no Chinese. v2 adds translations
   (possibly via LLM or sidecar `.zh.txt` files).

5. **Course selection UI** — v1 launches with the dialogue list pre-loaded.
   Future: dedicated selection screen with category checkboxes.

---

## Implementation phases

```
Phase 1 (this work session)
  ├─ transcript_parser.gleam + tests
  ├─ material_loader.gleam upgrade + tests
  ├─ content.gleam new types
  └─ Verify: unit tests pass, dialogue flattens correctly → Lesson

Phase 2 (platform shell work — separate PR)
  ├─ plushie: folder scan → AssetPair list
  └─ mob: folder scan → AssetPair list

Phase 3 (UI work — separate PR)
  └─ Course selection screen + role icons
```

---

## Acceptance criteria

| # | Criterion | Evidence |
|---|-----------|----------|
| 1 | 272 dialogues parse without crash | `material_loader.load_courses(pairs)` returns `Ok(List(Course))` |
| 2 | Category grouping correct | 6 Courses: Gas(42), Car(38), Res(55), Msk(52), Der(31), Gen(12) |
| 3 | Worthy turns filter correctly | No single-word answers end up as Phrases |
| 4 | Every resulting Lesson has audio = LocalPath(stem.mp3) | Round-trip test |
| 5 | Coach controller consumes Course → Lessons unchanged | Existing tests still pass |
| 6 | Wire protocol unchanged | v2 already encodes `audio` field; no update needed |
| 7 | 75 existing tests still pass after new code is mixed in | `gleam test` green |

---

## Recovery inventory — 2026-12-14

The working source tree at `assets/audio/` contained zero files. A separate
backup at `~/Downloads/medicalRecording/English-assets/` was inspected read-only
after the December 2026 source-audio loss.

### Verified backup contents

| Collection | Result |
|---|---|
| `audio/*.mp3` | **272 files**, 1,050,983,310 bytes; no zero-byte or partial-download extensions |
| `transcripts/*.txt` | **272 files**, 2,007,717 bytes; no zero-byte files |
| `split/` | **270 lesson directories, all non-empty**; 26,278 MP3 files and 26,545 total files including manifests/metadata; about 3.6 GiB |
| Audio/transcript ID sets | **Exact 1:1 match**: 272 audio stems and 272 transcript stems; no missing or extra IDs relative to the project's 272 transcripts |
| Audio technical validation | `ffprobe` recognized all **272/272** as MP3; `ffmpeg -v error` decoded all **272/272** to null output without errors |
| Audio durations | Approximately **398.51–1,114.66 seconds** per dialogue; approximately **186,853.52 seconds (51.9 hours)** total |
| Transcript identity | **272/272 byte-identical** to the current project transcripts by SHA-256 |
| Existing split comparison | Across the 118 currently non-empty project split lessons, **10,937 shared files were byte-identical and zero differed** |
| Empty project split lessons | All **152** empty project directories have a corresponding original MP3 and a non-empty split directory in the backup |
| Backup split gaps | `RES0002` and `RES0054` have audio/transcripts but no split directory; this does not block re-splitting from their original audio |

For `CAR0001`, the original MP3 is 3,442,455 bytes and decoded successfully as
approximately 625.86 seconds of 16 kHz mono audio. Its transcript is
byte-identical to the project copy, and the backup split directory contains
turn clips.

The backed-up audio modification times occupy
**2026-12-02 20:42:38–20:42:45**, before the affected project directories were
emptied at approximately **21:09–21:10** that day. This is consistent with the
backup having been created before the later loss, but completeness is
established by the counts and validation above, not by timestamps alone.

### Recovery priority decided by the owner

On 2026-12-14 the owner decided that **split output is not recovery-critical**.
`split/` is generated by the project's own `audio_splitter` and can be produced
again from the original MP3s. Do not spend further effort comparing, rescuing,
or restoring split clips or manifests. The authoritative recovery inputs are
the original MP3 files and transcripts.

The earlier split-comparison counts in this record are historical evidence
only, not a recovery requirement. Matching audio/transcript stems and
byte-identical transcripts establish course-ID coverage and text-copy identity;
successful decoding establishes playable, structurally valid audio. Neither
alone proves transcript-line alignment, which can be checked later during
normal splitter verification rather than as part of source-file recovery.

### Recovery constraints

No restoration, re-splitting, deletion, or overwrite was performed during this
inventory. Future recovery should focus on the **272 original MP3s**, not the
split tree. First copy them into a separate recovery destination and verify the
copied-file hashes against the source. Only after owner approval should the
verified originals be copied into `assets/audio/` without deleting or
overwriting unrelated files.

Any later re-splitting is a separate operation. Write generated output to a new
directory and never clean or replace `assets/split/` in place as part of source
recovery.

A temporary SHA-256/timestamp manifest for the 272 audio and 272 transcript
files was generated at `/tmp/speak_engl_backup_inventory_2026-12-14.json`. It is
outside the repository and is only a convenience for verifying an imminent
copy; regenerate it if it is no longer present.
