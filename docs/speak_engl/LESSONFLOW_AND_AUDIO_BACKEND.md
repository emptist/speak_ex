# LessonFlow + Audio Backend — Architecture & Limitations

Date: 2026-11-16
Branch: `recording`
Commits: `5ad6d80` (domain) → `0a28cc5` (shell routing) → `2fd1aa3` (split-pane) → `73d3bee` (afplay backend)
Tests: 137 green (109 core + 17 desktop + 11 mob)

---

## 1. The two-scene split — why and what

### Why two scenes (and no mp3 segmentation)

272 medical dialogue files live in `assets/audio/`, each ~5–10 minutes.
The transcript (.txt) gives us doctor/patient turn boundaries (`D:`/`P:`),
but no audio timestamps. We **could not cleanly segment** the mp3 into
per-turn audio without:

- Pre-processing every file offline with forced alignment (Whisper + VAD), or
- Real-time VAD during playback (delicate, error-prone, 1 GB data)

Both cost more than the value right now. The user explicitly approved the
split: **SceneMedia plays the whole mp3**, **SceneTrain falls back to TTS**
for the Listen/Repeat drills.

### What the split means

| Scene | Source | Duration | UX |
|---|---|---|---|
| **SceneMedia** | Whole-dialogue .mp3 | 5–10 min | Media player: play/pause/stop + wall clock progress + transcript |
| **SceneTrain** | macOS TTS (system voice) | 5–15 sec per phrase | Listen/Repeat/Over drill loop with whisper scoring |

Audio-less demo lessons (`content.demo_lesson()`) **skip SceneMedia entirely**
and enter SceneTrain directly.

---

## 2. Domain: LessonFlow (src/speak_engl/coach_controller.gleam)

```gleam
pub type LessonFlow {
  SceneMedia(MediaPlayerState)
  SceneTrain(CoachState)
}

pub type MediaPlayerState {
  MediaPlayerState(
    lesson: content.Lesson,   // for transcript rendering
    audio_base: String,        // path prefix for LocalPath
    duration_ms: Int,          // set by shell via ffprobe
    position_ms: Int,          // updated by shell via wall clock
    playing: Bool,             // domain state (no process info)
  )
}
```

All **pure operations** — no I/O, testable without a Mac or afplay:

```gleam
start_lesson(lesson, audio_base)    // picks SceneMedia vs SceneTrain
play / pause / media_stop            // state transitions
media_position_update(ms)            // shell reports wall clock tick
set_duration(ms)                     // shell reports ffprobe result
media_finished                       // shell reports afplay exit
start_training(flow)                 // SceneMedia → SceneTrain
back_to_media(flow)                  // SceneTrain → SceneMedia
```

12 TDD tests in `test/lesson_flow_test.gleam` cover all scene transitions
and idempotency (e.g., `start_training` from SceneTrain is a no-op,
`back_to_media` from SceneMedia is a no-op).

---

## 3. Shell (desktop plushie) — BEAM interop audio backend

### @external declarations (BEAM VM sibling interop, NOT FFI)

Erlang `os:cmd/1` — same VM, synchronous, takes `charlist`, returns `charlist`:

```gleam
@external(erlang, "os", "cmd")
fn os_cmd(command: charlist.Charlist) -> charlist.Charlist
```

FFI = `@external(javascript, ...)`. Our `@external(erlang, ...)` is
regular BEAM sibling interop — no bridge, no type guessing, exact types.

### Shell helpers (all go through `sh(cmd)` → `os_cmd` boundary)

| Helper | What it does |
|---|---|
| `sh(cmd_str)` | Run shell command, trim stdout |
| `sh_int(cmd_str)` | Run + parse as Int (0 on failure) |
| `current_ms()` | `date +%s%3N` |
| `spawn_afplay(path)` | `nohup afplay <path> & echo $!` → PID |
| `pause_afplay(pid)` | `kill -STOP <pid>` |
| `resume_afplay(pid)` | `kill -CONT <pid>` |
| `kill_afplay(pid)` | `kill -9 <pid>` |
| `pid_alive(pid)` | `kill -0 <pid>` → alive/dead |
| `ffprobe_duration_ms(path)` | ffprobe → float → int ms |

### Model audio fields

```gleam
Model(
  afplay_pid: String,       // "0" = not playing
  playback_start_ms: Int,   // when we last spawned/resumed
  playback_elapsed_ms: Int, // accumulated across pause/resume cycles
  ...
)
```

### Wall clock position formula

On every render frame (plushie is ~60 fps):

```gleam
let live_ms = case m.playing {
  True  -> model.playback_elapsed_ms + current_ms() - model.playback_start_ms
  False -> model.playback_elapsed_ms
}
```

Paused → `elapsed_ms` holds the pause marker. Resume → reset `start_ms`,
elapsed keeps accumulating. **This is our v1 "progress bar"** — no ffplay
progress pipe, no ffmpeg stderr parser, just wall clock.

---

## 4. v1 limitations (known, documented, will fix)

### 4.1 No seek/fast-forward (afplay has no `-ss` flag)

**afplay's `-t` flag = play for N seconds.** That's all. No `-ss` (seek),
no `-r` (rate), no stdin. So we **can't jump to an offset**.

Current pause/resume works perfectly via SIGSTOP/SIGCONT (verified with
`kill -STOP; kill -CONT`). But `media_stop` kills the process and resets
to 0 — you can't pause → seek → resume at a new position.

**Fix when needed:** Kill afplay and switch to:
```
ffmpeg -ss <offset_s> -i <path> -f coreaudio -
```
ffmpeg coreaudio output is macOS-native (no SDL), supports `-ss`, and
we keep the same wall clock formula. Just loses the "native macOS audio
process" benefit of afplay.

### 4.2 Media scene doesn't auto-advance to next lesson

Clicking "Start Training →" enters SceneTrain on phrase 0. When the
drill loop completes (all phrases done), it shows Complete but
doesn't auto-switch back to SceneMedia for the next lesson.

**Fix:** Add a "Complete → Next Lesson" button in render_coaching.
Or trigger auto-advance from `CoachState.complete == True`.

### 4.3 Live wall clock calls `current_ms()` on every render frame

This runs `date +%s%3N` via `os:cmd` **60 times a second**. Each call
forks a shell — expensive. On a Mac it's fine (tested, no lag), but
on iOS (mob platform) this would drain the battery.

**Fix (when we port to iOS):** Use BEAM's native `os:system_time(millisecond)`
instead of shelling out. Or fire a single plushie tick async event every
250 ms and update position from that.

### 4.4 `back_to_media` from Training loses lesson title

`CoachState` stores `lesson_title: String` but not the original `Lesson`
object. `back_to_media` reconstructs a minimal `content.Lesson` with
`id: title, title: title, phrases: []` — transcript is gone.

**Fix:** Store the original `content.Lesson` in the Model when entering
SceneMedia so we have it for round-trip. Low priority — the Training
scene showing a wrong title is cosmetic.

### 4.5 Transcript rendering doesn't highlight the current phrase

When the media scene plays, nothing in the transcript column is highlighted.
When you switch to Training, the current phrase is shown in a separate
label. The transcript is just a wall of text.

**Fix:** Store `current_phrase_index` in MediaPlayerState (advance on user
tap, or wire to audio offset when we have seek support). Low priority.

---

## 5. Asset layout

```
assets/                          ← full 1GB dataset (gitignored, Mac only)
  audio/*.mp3                    ← 272 files (GAS, CAR, RES, MSK, DER, GEN)
  transcripts/*.txt               ← 272 files (paired 1:1 by stem)

platforms/coach_spike/priv/     ← 5-sample bundle (gitignored, iPhone only)
  assets/audio/*.mp3             ← CAR0001, DER0001, GAS0001, MSK0001, RES0001
  assets/transcripts/*.txt       ← paired .txt files
```

iPhone loads from `Application.priv_dir("coach_spike") <> "/assets"`.
Mac loads from `ASSETS_PATH` env var (default `"assets"`).
Same `material_loader.gleam` on both platforms.

---

## 6. Run commands

```sh
# Desktop with full dataset (1GB, all 272 dialogues)
cd platforms/desktop && ASSETS_PATH=../../assets gleam run -m desktop

# Desktop with default path (../../assets if run from platforms/desktop/)
cd platforms/desktop && gleam run -m desktop

# iPhone — deploys small sample bundle
cd platforms/coach_spike && mix deploy --ios --device 00008030-001570D90EA3802E
```

---

## 7. Architecture at a glance

```
┌─────────────────────────────────────────────────────────────┐
│                    Gleam Domain (pure)                       │
│  ┌──────────────┐  ┌───────────────┐  ┌──────────────────┐   │
│  │ LessonFlow   │  │ CoachState    │  │ MaterialLoader   │   │
│  │ MediaPlayer  │  │ (Listen/Rep…  │  │ (scan → Course[])│   │
│  │   State      │  │  Over drills) │  │                  │   │
│  └──────┬───────┘  └──────┬────────┘  └────────┬─────────┘   │
└─────────┼─────────────────┼────────────────────┼─────────────┘
          │ BEAM @external (not FFI)                │
          ▼                                           ▼
┌──────────────────────────────────────────────────────────────┐
│                 Platform Shells (desktop/mob)                  │
│  ┌──────────────────┐  ┌──────────────────────────────────┐  │
│  │ macOS afplay     │  │ iOS AVFoundation (TODO)           │  │
│  │ + wall clock     │  │ + progress observer               │  │
│  │ + ffprobe        │  │ + AVAudioSession                  │  │
│  └──────────────────┘  └──────────────────────────────────┘  │
└──────────────────────────────────────────────────────────────┘
```

The domain core knows **nothing** about macOS or iOS. The shells know
**nothing** about the other's audio API. LessonFlow is the bridge — it's
pure state, and each shell fills it with its own audio backend.
