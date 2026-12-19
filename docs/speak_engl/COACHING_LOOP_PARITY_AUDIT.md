# Desktop ↔ Mobile Coaching Loop Parity Audit

**Date:** 2026-12-02
**Scope:** Every handler in desktop vs mobile shell, step-by-step coaching loop
**Purpose:** Verify mobile fully mirrors desktop design intent; platform diffs justified

---

## Loop Step-by-Step

| # | Step | Desktop How | Mobile How | Aligned? | Note |
|---|------|------------|------------|----------|------|
| 1 | **Start** (user taps Start) | `handle_main_action` → `coach_controller.speak()` → `[PlayAudio, StartTts]` → spawn `build_afplay_launch_cmd` (Unix PID capture) | `{:tap, :speak}` → `handle_speak()` → `[PlayAudio, StartTts]` → `Mob.Audio.play()` + `Mob.Speech.speak()` | ✅ | Desktop serializes; mobile overlaps mp3+TTS (both work) |
| 2 | **mp3 → TTS begins** | afplay_launch worker → `on_afplay_launched` → `listen_task_with_afplay` wait_for_pid → AsyncEvent("tts_ready") → `on_tts_ready` → spawn `voice.speak` worker | Mobile plays mp3 + TTS together in step 1 (AVAudioPlayer + AVSpeechSynthesizer) | ⚠️ Platform diff | Desktop needs serial pipeline because `os_cmd` blocks shell workers |
| 3 | **TTS done → auto-STT** | `on_tts_done` → **discards `tts_done()` return** `let #(state, _) = ...` → passes `[]` to step() → **shell manually spawns STT watch_task** (Gleam DOESN'T emit StartStt here) | `{:speech, :done}` context=:phrase → `handle_tts_done()` → `handle_listen()` (emits `[StartStt]`) → `MobSpeech.listen()` | ✅ Aligned intent | Same behavior; different path. Desktop discards Gleam command (dead code). Mobile delegates to Gleam |
| 4 | **STT → transcript** | AsyncEvent("stt") → `on_stt_done` → decode whisper `"OK:<text>"` → `submit_to_controller` | `{:speech, :final, text}` → `finish_attempt()` → `MobSpeech.stop()` (CRITICAL: iOS continuous recognizer MUST be explicitly stopped) → `handle_submit()` | ✅ | Desktop whisper VAD auto-stops on silence; iOS needs explicit stop |
| 5 | **Feedback TTS** | `submit_to_controller` → `build_feedback_tts(coach_state)` → spawn `voice.speak(feedback_text)` tag="feedback_tts" | `translate_side_effects :show_feedback` → `feedback_tts(state)` wrapper → `Mob.Speech.speak(text)` + `:tts_context=:feedback` | ✅ | `build_feedback_tts` moved to shared `coach_ui.gleam` — both shells call same function |
| 6 | **Feedback TTS done → auto-next-round** | AsyncEvent("feedback_tts") → `on_feedback_tts_done` → `coach_controller.speak()` → full circle | `{:speech, :done}` context=:feedback + `:pending_auto_advance=true` → `auto_advance()` wrapper → `coach_controller.speak()` → full circle | ✅ | Different dispatch (AsyncEvent tag vs :tts_context assign). Same effect |
| 7a | **Pause — cancel everything** | Three guard flags: `drill_running=False` (master switch), `tts_ready_to_play=False` (guard pending voice.speak), `tts_speaking=True` (disable button). `voice.speak` CANNOT be killed — `os:cmd say` sync shell → workers finish naturally, AsyncEvent arrives, handlers check flag and DROP | `pause_all()`: (1) `handle_stop()` (2) `MobSpeech.stop()` (3) `Mob.Speech.stop_speaking()` (4) `Mob.Audio.stop_playback()` (5) cancel timers (6) clear flags (7) `:ready`. **No guard flags needed — iOS cancels everything instantly** | ⚠️ Platform diff | **Mobile is BETTER here** — guard flags are a desktop workaround for `os:cmd say` limitation |
| 7b | **Safety timeouts** | whisper VAD silence_timeout=15s + 50s max cap (hardcoded in voice module). No TTS timeout — `os:cmd say` returns synchronously | TTS: 10s `Process.send_after` fallback (iOS may not send `:done`). STT: 60s safety cap (`@stt_safety_cap_ms`) — iOS SFSpeechRecognizer pause detection fires long before this | ⚠️ Platform diff | Different platform callback reliability |

---

## UiCommand → Shell Handling Matrix

| UiCommand | Desktop | Mobile | Gap |
|----------|---------|--------|-----|
| `StartTts` | AsyncEvent pipeline (tts_ready → spawn voice.speak) | `Mob.Speech.speak()` | ✅ |
| `PlayAudio(src)` | build_afplay_launch_cmd → `os_cmd afplay` | `Mob.Audio.play()` | ✅ |
| `StartStt` | ❌ NOT HANDLED — Gleam doesn't emit it; shell spawns STT directly | `MobSpeech.listen()` via `handle_listen()` | ⚠️ Platform diff — desktop shell owns STT lifecycle |
| `StopStt` | ⚠️ Implicit — `voice.signal_stop_pid(capture_pid)` | ✅ `handle_stop()` + `MobSpeech.stop()` | ⚠️ |
| `TtsFinished` | ❌ DISCARDED — `on_tts_done` does `let #(state, _) = tts_done()` passes `[]` to step() | ✅ `gleam_status([TtsFinished], :listening)` → `:listening` | ⚠️ Desktop dead code |
| `AudioFinished` | ❌ DEAD CODE — `status_for` case exists but NO handler emits it (desktop serializes via wait_for_pid) | ✅ `handle_audio_done()` when audio finishes and TTS not running | ⚠️ Platform diff |
| `ShowFeedback` | ✅ feedback_tts voice.speak worker | ✅ `Mob.Speech.speak(feedback_text)` + `:tts_context=:feedback` | ✅ |
| `AutoAdvance` | ❌ NOT READ FROM COMMAND LIST — uses AsyncEvent("feedback_tts") → `on_feedback_tts_done` | ✅ assign `:pending_auto_advance=true`, consumed in feedback-done callback | ⚠️ Both correct, different mechanisms |
| `RoundReady` | ✅ in `status_for` → `:ready` | ✅ in `gleam_status` → `:ready` | ✅ |
| `LessonComplete` | ✅ in `status_for` → `:complete` | ✅ in `gleam_status` → `:complete` | ✅ |
| `RecoverReady` | ✅ in `status_for` but **never emitted** by any handler | ✅ in `gleam_status` but **never called** | ⚠️ Dead code both sides |
| `SttListening/SttProcessing` | ✅ in `status_for` but **never emitted** by any handler | ❌ `_cmd` catch-all (ignored) | ⚠️ Mismatch — dead on both sides |

---

## Dead Code (not urgent, cleanup when touching)

| Dead Path | Why Dead |
|-----------|----------|
| `coach_controller.recover()` / `RecoverReady` | Neither shell ever calls it. No error recovery path exists. |
| `coach_controller.stt_listening()` / `stt_processing()` | Desktop shell owns STT lifecycle (whisper VAD); Mobile `_cmd` catch-all ignores. |
| `coach_controller.audio_done()` on desktop | Desktop serializes mp3→TTS via worker wait_for_pid; never emits `AudioFinished`. |
| `coach_ui.gleam` `CoachStatus` vs `screen_model.gleam` `CoachStatus` | Desktop model has `SetupMic`/`StatusError` variants that shared enum doesn't have. Two separate `CoachStatus` types. |

---

## Platform Capability Justification (Why Mobile Is Simpler)

| Capability | Desktop (plushie) | Mobile (Mob) | Mobile BETTER? |
|------------|-------------------|--------------|----------------|
| TTS | `os:cmd say` sync shell — **CANNOT KILL** | `AVSpeechSynthesizer` async NIF — `stop_speaking()` instantly | ✅ Yes |
| mp3 | `os_cmd("afplay ... & echo $!")` + `kill -TERM PID` | `AVAudioPlayer` NIF — `stop_playback()` instantly | ✅ Yes |
| STT pause detection | **Self-written Gleam VAD** (ffmpeg capture + `rms_energy` + `silence_timeout=15s`) | `SFSpeechRecognizer` built-in → `.final` callback | ✅ Yes |
| Pause stops everything? | ❌ voice.speak can't be killed — guard flags prevent new side effects only | ✅ All three resources instantly stopped | ✅ Yes |
| Guard flags needed? | ✅ Three (`drill_running`, `tts_ready_to_play`, `tts_speaking`) | ❌ Zero needed | ✅ Yes |

**Conclusion:** Mobile shell simplicity is NOT better design — it's better framework.
Desktop's three guard flags are a necessary workaround for plushie's inability to
cancel shell-backed IO. Wait for better desktop framework (ROADMAP.md §5).

---

## Bugs Found & Fixed This Session

| Bug | File:Line | Fix | Commit |
|-----|-----------|-----|--------|
| **Wrong variable for post-TTS status** | `coach_screen_live.ex:211,240` | `gleam_status(commands, :listening)` → `gleam_status(listen_cmds, :listening)` — `commands` from `handle_tts_done()` gave `[TtsFinished]`:listening; `listen_cmds` from `handle_listen()` gave `[StartStt]`:recording. STT IS recording → status must be `:recording` | `bbb0082` |
| **`translate_side_effects` never called in `finish_attempt`** | `coach_screen_live.ex:275` | Gleam submit emits `[ShowFeedback, AutoAdvance]` — were SILENTLY DISCARDED. Added call. | `099d300` |
| **Over/Repeat/Listen buttons — manual STT start** | buttons_row | Deleted. Auto-loop: TTS done → auto-STT → iOS pause `.final` → submit → feedback TTS → auto-next-round | `70ec403` |
| **3s timer instead of feedback TTS** | originally `@auto_advance_delay_ms 3_000` | Deleted — replaced by `Mob.Speech.speak(feedback_text)` + event-driven `{:speech, :done}` context=:feedback | `78980e0` + `099d300` |
| **Wrongly assumed Mob.Speech.stop_speaking / Mob.Audio.stop_playback didn't exist** | `pause_all` | Read `deps/mob/lib/mob/speech.ex` and `audio.ex` — both exist. Fixed pause_all to call them. | `c08a293` |

---

## Architecture Verdict

**Shared Gleam domain contract is solid.** Both platforms correctly consume:
- `speak` → `[PlayAudio, StartTts]` → TTS + audio
- `submit` → `[ShowFeedback, AutoAdvance]` → feedback TTS + auto-next-round
- `build_feedback_tts` → identical feedback phrasing (moved to shared `coach_ui.gleam`)
- `status_from_commands` → identical status mapping (shared `coach_ui.gleam`)

**Two architectural differences (deliberate, justified):**
1. **STT lifecycle ownership**: Desktop shell spawns watch_task directly (whisper VAD); mobile calls Gleam `handle_listen()` → `MobSpeech.listen()`.
2. **Status transition authority**: Desktop `screen_model.status_for` owns transitions internally (fold over commands), but many handlers pass `[]` to `step()`. Mobile fully delegates to Gleam `status_from_commands`. **Mobile approach is cleaner.**

**Desktop should NOT be "improved" to match mobile — it's blocked by plushie framework limitations.** Deferred until better desktop framework.

---

## Related Docs

- `docs/DESKTOP_VS_MOBILE_ARCHITECTURE.md` — platform capability gap analysis
- `docs/TYPE_HYGIENE_AUDIT_2026-12-02.md` — 6 HIGH + 7 MEDIUM findings
- `.planning/design-goals.md` — user's verbatim design intent
