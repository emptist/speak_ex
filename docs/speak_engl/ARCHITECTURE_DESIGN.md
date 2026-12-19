# Desktop vs Mobile — Architecture Comparison (2026-12-02)

> **Purpose:** This document captures the FULL architectural comparison after a
> complete read of desktop's orchestration and mobile's current state. It is the
> reference for all future platform-parity work. The user's scenario (one-handed
> distraction, auto-everything after first tap) is the driving constraint — both
> platforms MUST satisfy it identically. Any platform difference must be EXPLICITLY
> documented and JUSTIFIED, not accidentally created.
>
> **Critical lesson from this session:** When mobile lags 40+ commits behind desktop,
> reading desktop's existing code is the fastest path to understanding what mobile
> SHOULD do. Inventing a timer is always the wrong answer — desktop solved that problem
> three months ago with a TTS-done event callback.

---

## 1. Public vs Platform — The Boundary Rules

### Rule 1: Public domain never imports platform types

```
┌─ PUBLIC DOMAIN (src/speak_engl/) ──────────────────────────────┐
│ coach_controller.gleam — state machine, session advancement    │
│ conversation.gleam — scoring, Session, CoachPlan               │
│ ui_command.gleam — command vocabulary (12 variants)           │
│ coach_ui.gleam — CoachStatus enum + build_feedback_tts()      │
│ content.gleam — Course, Lesson, Phrase data                    │
│ material_loader.gleam — lesson loading                         │
│                                                                │
│ IMPORTS: gleam/{list,string,float,int,option,bool} + each other│
│ MUST NOT import: platform/, mobile, desktop, voice, mob, plushie│
│ MUST NOT have: @external, OsCmd, Process, PID, socket         │
└────────────────────────────────────────────────────────────────┘
          │                       │
          │ #(CoachState, List(UiCommand)) — pure data tuple
          │ Domain emits WHAT. Platforms decide HOW + WHEN.
          ▼                       ▼
┌─ DESKTOP PLATFORM ──┐    ┌─ MOBILE PLATFORM ─────────┐
│ screen_model.gleam   │    │ coach_screen.gleam       │
│ screen_update.gleam  │    │ (adapter — thin pass)    │
│ voice.gleam          │    │ coach_screen_live.ex     │
│                      │    │ (Elixir shell)           │
│ SHELL OWNS:          │    │                          │
│ - Model opaque type  │    │ SHELL OWNS:              │
│ - AsyncEvent handlers│    │ - :status atom store     │
│ - 3 guard flags      │    │ - Mob.Speech/Audio calls │
│ - command.task spawning│ │ - GenServer handle_info  │
│ - os_cmd @externals  │    │ - guard_state helper     │
│ - voice.speak/ffmpeg │    │ - Process.send_after     │
│ - build_feedback_tts │    │                          │
│   ⚠️ THIS MUST MOVE  │    │                          │
│   TO PUBLIC DOMAIN   │    │                          │
└──────────────────────┘    └──────────────────────────┘
```

### Rule 2: Each platform shell owns three concerns

| Concern | Question | Who decides |
|---------|----------|-------------|
| **WHAT** | "What should happen next?" | Public domain (emits List(UiCommand)) |
| **WHEN** | "At what time / event do we trigger it?" | Platform shell (event handlers, timers, callbacks) |
| **HOW** | "What platform call do we make?" | Platform shell (os_cmd, Mob.Speech, plushie command.task) |

### Rule 3: Platform shells MUST NOT invent domain decisions

**Correct:** Shell receives `UiCommand.AutoAdvance` → schedules platform timing → calls Gleam `coach_controller.speak()`

**Wrong:** Shell invents its own auto-play loop WITHOUT Gleam emitting AutoAdvance (this is what happened during the 40+ desktop commits — Gleam domain didn't know about auto-advance, only shell did).

**Wrong:** Shell hardcodes String values that Gleam should emit (mobile writing `"error"` status that Gleam never emits — documented in CLOBBER_BUG_AND_GUARD_STATE.md).

---

## 2. Complete Desktop Loop Trace

### State Machine

```
drill_running  tts_ready_to_play  tts_speaking  Phase                 Button Guard
─────────────  ────────────────  ────────────  ───────────          ────────────
False          False             False         Ready/Complete        "Start" enabled
True           True              False         After Start/afplay    "Stop"
True           any               True         voice.speak running    "Speaking..." disabled
True           False             False         STT listening         "Stop" (recording)
True           False             False         Scoring/Feedback      "Stop"
False          False             True          voice.speak post-Stop  auto-clears
```

### Step-by-Step

| Step | User/Event | Gleam Domain WHAT | Shell WHEN + HOW | Guard Flag |
|------|------------|-------------------|------------------|------------|
| 1 | Tap Start | `coach_controller.speak()` → `[PlayAudio, StartTts]` | `build_afplay_launch_cmd()` → worker `os_cmd("afplay ... & echo $!")` | `tts_speaking` disables button |
| 2a | afplay PID arrives (AsyncEvent tag="afplay_launch") | — | Decodes PID, sets `tts_ready_to_play=True`, spawns `listen_task_with_afplay` worker (polls `kill -0` till afplay exits) | `drill_running=False` → drop |
| 2b | afplay exits (AsyncEvent tag="tts_ready") | — | Sets `tts_speaking=True`, spawns voice.speak worker (`os_cmd("say ...")`) | `tts_ready_to_play=False` → drop |
| 3 | TTS done (AsyncEvent tag="tts_speak") | `coach_controller.tts_done()` → `[TtsFinished]` | Clears `tts_speaking=False` (ALWAYS, even post-Stop), spawns STT watch_task | `drill_running=False` → clear only |
| 4 | whisper done (AsyncEvent tag="stt") | `coach_controller.submit(coach, text)` → `[ShowFeedback, AutoAdvance]` | Calls `build_feedback_tts(state)` → spawns `command.task("feedback_tts")` → worker `voice.speak(feedback_text)` | `drill_running=False` → drop |
| 5 | Feedback TTS done (AsyncEvent tag="feedback_tts") | `coach_controller.speak()` → `[PlayAudio, StartTts]` (same call as Step 1!) | `on_feedback_tts_done` → `build_afplay_launch_cmd()` → **full circle back to Step 2a** | `drill_running=False` → drop |
| 6a | Stop during afplay/tts_ready window | — | `kill -TERM afplay_pid`; `tts_ready_to_play=False` blocks voice.speak spawn | — |
| 6b | Stop during voice.speak | — | voice.speak worker CANNOT be killed! Finishes naturally. `on_tts_done` clears `tts_speaking=False`, checks `drill_running=False`, drops STT spawn | — |
| 6c | Stop during STT/feedback | — | `voice.signal_stop_capture(capture_pid)` | — |

### Three guard flags exist because plushie can't cancel workers

| Flag | Purpose | Why a separate flag |
|------|---------|---------------------|
| `drill_running` | Master switch — all AsyncEvent handlers check this | voice.speak worker can't be killed; after Stop during voice.speak, `on_tts_done` must still fire (can't block on drill_running=False) |
| `tts_ready_to_play` | Pre-voice gate — Stop during afplay window blocks voice.speak spawn | voice.speak can't be killed; we can still block it from STARTING |
| `tts_speaking` | Button disable + cleanup after post-Stop voice | Transient "Speaking..." state after user stopped — must auto-clear so button re-enables |

---

## 3. Mobile vs Desktop — What's Aligned, What's Not

### ✅ Already Aligned

| Aspect | Desktop | Mobile | Notes |
|--------|---------|--------|-------|
| CoachStatus enum | ✅ (now uses shared from coach_ui) | ✅ (uses shared) | Fixed 2026-12-02 |
| AutoAdvance command | ✅ emit + consume | ✅ emit + consume (timer → replacing with TTS callback) | Gleam domain emit correct |
| Three guard flags | ✅ desktop-only | ✅ mobile doesn't need (GenServer cancels reliably) | Platform difference justified |
| Elixir `guard_state` pattern | N/A (Gleam plushie has no handle_info callbacks) | ✅ | Platform difference justified — mobile needs it, desktop doesn't |
| One-button Start↔Pause concept | ⚠️ Has Over button (wait — desktop doesn't?) | ⚠️ Has Over button | Wait, let me re-check desktop Over... |

### ❌ NOT Aligned — Mobile Missing Desktop Features

| Feature | Desktop | Mobile | Root Cause |
|---------|---------|--------|-----------|
| **Feedback TTS** | ✅ `build_feedback_tts()` + `voice.speak()` + `on_feedback_tts_done` | ❌ Text-only render, 3s timer | `build_feedback_tts()` lives in desktop shell (should be public!) + I wrote a timer instead of TTS |
| **Auto-advance trigger** | After feedback TTS :done event | After 3s timer | Same root cause as above |
| **STT auto-stop (VAD)** | ✅ voice.await_capture blocks till silence_timeout | ❌ User must tap Over | iOS MobSpeech.listen has no VAD — platform gap, not code gap |
| **Submit → auto-play without taps** | ✅ Full loop: tap Start → never tap again till lesson complete | ❌ Broken at feedback (no TTS → timer hack → then auto-advance) | Feedback TTS missing → timer hack → still partially works but wrong |

### ⚠️ Public Module Pollution

| Case | What happened | Correct fix |
|------|---------------|-------------|
| `screen_model.build_feedback_tts()` in desktop shell | Pure String concat, no platform deps, but lives in platform shell | **MOVE to `src/speak_engl/coach_ui.gleam`** |
| `screen_model.status_for()` last-wins fold vs shared `coach_ui.status_from_commands()` first-wins | Desktop shell duplicates shared logic with DIFFERENT semantics | Desktop MUST use `coach_ui.status_from_commands()` (or make `status_for` delegate to it) |
| Desktop `CoachStatus` has 8 variants; mobile shared has 6 | `SetupMic` + `StatusError` are desktop-only extensions | Acceptable if documented as platform extensions (but ideally should be shared or removed) |

---

## 4. What Mobile Needs From Desktop (Right Now)

### 4a. Move `build_feedback_tts` to Public Domain (Gleam)

**Desktop current location:** `platforms/desktop/src/desktop/screen_model.gleam:540`

**Correct location:** `src/speak_engl/coach_ui.gleam` (pure String building, two platforms need it)

**What it does:** Concatenates `CoachState.user_spoke` + `practiced_text` + `accuracy` + `missing` + `hint` into a natural-language spoken sentence. No platform deps — imports `gleam/string` only.

### 4b. Feedback TTS Event (Elixir)

**Desktop equivalent:** `voice.speak(build_feedback_tts(state))` → `AsyncEvent("feedback_tts", Ok)` → `on_feedback_tts_done` → `coach_controller.speak()`

**Mobile implementation:**
1. Gleam adapter exposes `feedback_tts(state) -> String` wrapper
2. Elixir shim: after submit's ShowFeedback, call Mob.Speech.speak(feedback_text)
3. Store `:tts_context = :feedback` assign (vs `:phrase` for normal TTS)
4. `{:speech, :done}` callback: check `:tts_context == :feedback` → call Gleam `auto_advance()`
5. Auto-advance calls `coach_controller.speak()` → Mob.Speech.speak(phrase) + Mob.Audio.play(mp3)

### 4c. Delete the 3s Timer (I Created This Garbage)

- `@auto_advance_delay_ms 3_000` constant
- `_auto_advance_side_effect()` helper
- `Process.send_after(self(), {:auto_advance_timer}, ...)` in translate_side_effects
- `handle_info({:auto_advance_timer}, socket)` handler
- `:auto_advance_timer` assign

Replace with: `Mob.Speech.speak(feedback_text)` + `:tts_context` assign + `{:speech, :done}` callback guard.

### 4d. Over Button — NOT Fixable in Code Alone

Desktop has NO Over button — VAD auto-stops STT on silence. Mobile has Over because iOS `MobSpeech.listen` returns a continuous stream without silence detection.

**Options (future work):**
1. Implement client-side VAD on mobile (detect silence via audio level, stop after N seconds)
2. Accept Over button as platform difference (document it)
3. Make it a Pause button that stops everything and resumes

**Not in scope right now** — feedback TTS + auto-advance is the critical parity gap.

---

## 5. What Desktop Needs To Fix (Low Priority — Deferred)

| Issue | Fix | Priority |
|-------|-----|----------|
| `screen_model.status_for()` duplicates shared `status_from_commands()` with different semantics | Make `status_for` delegate to shared, or remove it | Low (deferred — desktop broken, but mobile correct) |
| Desktop `CoachStatus` has `SetupMic` + `StatusError` variants not in shared | Document as platform extension | Low |
| Three guard flags could be unified into one state enum | Would require massive refactor of plushie Actor | Very low |

---

## 6. Implementation Plan (Correct Order)

### Phase A — Public Domain (Gleam, no platform deps) ✅ DONE
Move `build_feedback_tts` from desktop shell to `src/speak_engl/coach_ui.gleam`.

### Phase B — Mobile Gleam Adapter ✅ DONE
Add `coach_screen.gleam: pub fn feedback_tts(state) -> String` wrapper.

### Phase C — Mobile Elixir Shell ✅ DONE
- Delete 3s timer
- submit path: translate_side_effects (was SILENTLY DISCARDED before!)
- :show_feedback → Mob.Speech.speak(feedback_text) + :tts_context=:feedback
- :auto_advance → assign :pending_auto_advance=true
- {:speech, :done} → case :tts_context → feedback path calls Gleam auto_advance()
- TTS done → ALSO auto-starts STT via handle_listen() (mirrors desktop on_tts_done)
- Over button deleted → iOS pause detection fires .final callback
- Safety cap 10s → 60s (iOS has built-in pause detection; 60s only for absolute safety)

### Phase D — One-Button Start↔Pause ✅ DONE
- Button toggles on :status (drill running → Pause, idle → Start)
- pause_all: MobSpeech.stop + Mob.Speech.stop_speaking + Mob.Audio.stop_playback + cancel timers + clear flags + :ready
- iOS can stop EVERYTHING instantly (native AVSpeechSynthesizer.stopSpeaking / AVAudioPlayer.stop)

### Phase E — Desktop Deferred (platform framework immature)
Desktop plushie framework limitations:
- `voice.speak` uses `os:cmd say` — synchronous shell command, CANNOT be killed
- No native iOS-level TTS API, no native mp3 API, no native STT API
- Result: three guard flags needed (drill_running / tts_ready_to_play / tts_speaking)
- Plus: screen_model duplicates shared CoachStatus enum (SetupMic / StatusError variants)
- Plus: screen_model.status_for() last-wins vs coach_ui.status_from_commands() first-wins

Mobile needs NONE of these workarounds because Mob framework exposes native iOS APIs:
- Mob.Speech.speak() → AVSpeechSynthesizer (async, cancelable via stop_speaking)
- Mob.Audio.play() → AVAudioPlayer (cancelable via stop_playback)
- MobSpeech.listen() → SFSpeechRecognizer continuous recognition (pause detection built-in → .final callback)
- MobSpeech.stop() → explicit STT stop

**Conclusion:** Mobile shell is SIMPLER because Mob framework is MORE MATURE.
Desktop shell complexity is a direct consequence of plushie's limitations, not
bad design. Desktop SHOULD NOT try to become simpler — it's blocked by framework.
Wait for better desktop framework instead of pouring more patches.

## 7. Platform Capability Gap (Why Mobile Is Easier)

| Capability | Mobile (Mob framework) | Desktop (plushie framework) |
|------------|------------------------|-----------------------------|
| TTS API | AVSpeechSynthesizer (native, async, cancelable via `stop_speaking()`) | `os:cmd say` (shell command, SYNCHRONOUS, CANNOT KILL) |
| mp3 API | AVAudioPlayer (native, cancelable via `stop_playback()`) | `os_cmd("afplay ... & echo $!")` + `kill -TERM PID` |
| STT API | SFSpeechRecognizer (native continuous recognition, BUILT-IN pause detection → `.final` callback) | ffmpeg capture + custom Gleam VAD loop (rms_energy + silence_timeout) |
| Pause can stop everything? | ✅ Yes — all three resources instantly | ❌ No — voice.speak will finish naturally after Stop |
| Need guard flags? | ❌ No | ✅ Yes — three flags compensate for inability to cancel |
| Auto-loop complexity | Simple — platform handles timing | Complex — manual spawn, watch_task, AsyncEvent dispatch |

**Key insight (2026-12-02):** The complexity in desktop shell is NOT because
desktop design is wrong. It's because plushie doesn't provide the same native
APIs that Mob does. Mobile can be simpler because the framework is more mature.
Desktop should stay on deferred list — pouring more patches into plushie is
wasting effort that could wait for a better desktop framework.

---

## Related Docs

- `.planning/design-goals.md` — user's verbatim design intent + mobile facts M1-M7
- `docs/TYPE_HYGIENE_AUDIT_2026-12-02.md` — 6 HIGH + 7 MEDIUM + 2 LOW findings
- `docs/CLOBBER_BUG_AND_GUARD_STATE.md` — platform callback guard pattern

---

## 8. Lessons This Session Taught

| # | Lesson | Where I went wrong |
|---|--------|--------------------|
| 1 | **Desktop is the reference design** — mobile should mirror, not invent | I invented a 3s timer because I didn't read desktop's `on_feedback_tts_done` handler |
| 2 | **Timer without platform callback is always wrong** — if desktop solved it with an event, mobile can too | Timer is a band-aid for not finding the right platform callback |
| 3 | **Write Gleam domain first, verify it compiles, THEN touch Elixir** — GDLTDD prevents you from inventing Elixir behavior that Gleam never emits | I wrote timer + Elixir callback before Gleam even had feedback TTS |
| 4 | **Every String in a platform shell that should be in public domain — probably is** | `build_feedback_tts()` is pure String concat, no platform deps, but lives in desktop shell |
| 5 | **Don't write Elixir when Gleam can handle it** — Elixir is for macros (use Mob.Screen), Process.send_after, Mob.Speech/Audio calls. Everything else is Gleam | I wrote `gleam_status()` helper, timer infrastructure that should never have existed |
| 6 | **Platform-specific guard flags MUST be justified by a platform bug** | Desktop's three flags exist because plushie can't cancel workers. Mobile doesn't need them because GenServer can. Don't add flags unless you can name the platform bug they fix |

---

## Related Docs

- `.planning/design-goals.md` — user's verbatim design intent
- `docs/TYPE_HYGIENE_AUDIT_2026-12-02.md` — type hygiene findings (CoachStatus, AutoAdvance, enums)
- `docs/CLOBBER_BUG_AND_GUARD_STATE.md` — platform callback guard pattern
- `docs/GLEAM_PATTERNS_LEARNED_2026-11-17.md` — earlier code patterns + AI mistakes
