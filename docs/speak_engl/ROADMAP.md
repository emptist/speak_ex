# Roadmap — Mobile-Only

> **Current status correction (2026-12-15):** the auto-loop described below is
> intended design, not verified working behavior. The current selector is
> Courses cards → Lessons (with a six-book native action sheet) → Coach. The
> 01-05 deployed build passed on-device logical-tree/event and screenshot
> checks for whole-card opening, on-device progress counts, inert
> Available-soon cards, Ready/Start/Pause, selection preservation, and stack
> restoration. Physical finger taps/left-edge pan and full visual acceptance
> of the clipped small-screen action sheet still need owner confirmation.
> On 2026-12-15, R2 passed two device-assisted real speech-recognition rounds
> with visible scores, single quiet submission, distinct Samantha/Aaron stage
> IDs, and feedback-driven auto-advance. Human latency/voice acceptance and
> the final iOS button appearance remain open; see
> [the R2 record](phases/02-r2-coach-loop/02-01-PLAN.md). Start with
> [the 01-05 summary](phases/01-course-selection/01-05-SUMMARY.md),
> [MOB_REVIEW_2026-12-09.md](../MOB_REVIEW_2026-12-09.md), and the R0–R3 gates in
> [transaction-a-course-selection-plan.md](transaction-a-course-selection-plan.md).
> Durable Session/Turn timestamps and records, MainLine/Jumped origin,
> BookProgress, review scheduling, and comprehensive scoring history are the
> later J/G work specified in the parity audit and transaction plan; the
> current selector must not invent completion from navigation events.

**Decision date:** 2026-12-02 — Branch `mobil-only`
**Decision:** **Desktop abandoned.** Focus 100% on mobile (iOS via Mob + Elixir).

---

## Why Desktop Is Abandoned

1. **Plushie framework not mature enough.** `os:cmd say` is synchronous shell —
   TTS CANNOT BE KILLED on macOS. Three guard flags are a workaround for this
   fundamental limitation (see `docs/ARCHITECTURE_DESIGN.md` §7 platform gap table).
2. **Users use phones for English practice.** Desktop was a prototype; mobile is
   where real study happens. iOS HIG, Apple ecosystem integration, always-on pocket
   presence.
3. **iPhone apps can run on MacBook.** Apple Silicon Macs can run iOS apps directly.
   Desktop has no unique value proposition — just another surface for the same app.
4. **Mobil framework is production-ready.** Mob exposes native iOS APIs (AVSpeechSynthesizer,
   AVAudioPlayer, SFSpeechRecognizer) as cancelable NIFs. plushie provides nothing
   comparable for TTS/mp3/STT. Mobile shell is SIMPLER because framework is BETTER.

---

## Current State — Mobile Auto-Loop Complete

One-button design: **Start ↔ Pause**. User taps ONCE at beginning; the app
drives everything else. User only taps again when they want to stop.

```
Start → original mp3 (if present) → Assistant demo TTS → Teacher instruction TTS
  → Teacher done → auto-STT (MobSpeech.listen)
  → User speaks → partials refresh 5 s quiet timer; final also converges
  → one attempt-scoped submit → feedback UI + Teacher TTS
  → Real feedback done → auto-next-round
  → ... repeats until :complete
  → Pause ANY TIME → invalidate attempt/stages + stop speech/audio/STT
```

### Gleam Domain (shared, 100% doc-led)

| Module | Status |
|--------|--------|
| `coach_controller.gleam` | ✅ Done — 10 public handlers, all emit UiCommands |
| `ui_command.gleam` | ✅ Done — 12 variants (StartTts, PlayAudio, StartStt, StopStt, ...) |
| `coach_ui.gleam` | ✅ Done — shared `CoachStatus` enum + `status_from_commands` + `build_feedback_tts` |
| `content.gleam`, `conversation.gleam`, `scoring.gleam`, `language.gleam` | ✅ Done |

### Mobile Shell

| File | Status |
|------|--------|
| `coach_screen_live.ex` | ✅ Done — 596 lines, GenServer, ONE button, auto-loop, pause_all |
| `coach_screen.gleam` | ✅ Done — thin adapter over domain, `feedback_tts()`, `auto_advance()` |
| `mob_bridge.gleam` | ✅ Done |

### Platform IO (iOS native, cancelable)

| Resource | API | Can Cancel Instantly? |
|----------|-----|----------------------|
| TTS | `Mob.Speech.speak()` → AVSpeechSynthesizer | ✅ `stop_speaking()` |
| mp3 | `Mob.Audio.play()` → AVAudioPlayer | ✅ `stop_playback()` |
| STT | `MobSpeech.listen()` → SFSpeechRecognizer | ✅ `MobSpeech.stop()` |
| STT pause detection | Built into iOS → `.final` callback | Auto-stops, no manual tap needed |

---

## Remaining Work (after mobile-first commit)

### Low Priority — Cleanup

| Item | Why Not Urgent |
|------|----------------|
| Dead Gleam domain functions: `recover()`, `stt_listening()`, `stt_processing()` | Neither shell ever calls them; compile-clean; documented |
| `alignment/` platform — purpose unclear | 2706 bytes, 2601 manifest.toml — investigate before deleting |
| Desktop shell-specific patterns in Gleam `///` comments | Keep — they explain `MOVED FROM` history and contract scope |

### Next Phase — Mobile Feature Additions (only after real-device QA)

1. **Material selection screen** — Course/lesson picker (user mentioned this separately)
2. **Feedback improvements** — accuracy more granular than binary "correct"/"close"
3. **Error recovery paths** — currently all platform errors silently no-op; user should see a toast
4. **Build pipeline hardening** — release pipeline for TestFlight

---

## Gates to Revisit Desktop

Desktop becomes a priority ONLY when ALL of these are true:

- [ ] A mature Gleam desktop framework appears that gives us native TTS/mp3/STT APIs
  (not shell `os:cmd` wrappers)
- [ ] Mobile is stable for 4+ weeks with zero crash reports
- [ ] Product decision: desktop needs to ship to real users (not prototype)

---

## Related Documents

| Doc | What It Covers |
|-----|---------------|
| `docs/ARCHITECTURE_DESIGN.md` | Platform capability gap (Mob vs plushie — why mobile wins) |
| `docs/COACHING_LOOP_PARITY_AUDIT.md` | 7-step loop verification, UiCommand matrix, bugs found & fixed |
| `docs/CLOBBER_BUG_AND_GUARD_STATE.md` | Platform callback guard pattern |
| `docs/TYPE_HYGIENE_AUDIT_2026-12-02.md` | 6 HIGH + 7 MEDIUM findings |
| `.planning/design-goals.md` | User's verbatim design intent |
