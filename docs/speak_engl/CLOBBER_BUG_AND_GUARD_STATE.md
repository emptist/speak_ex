# Clobber Bug — Platform Callbacks Must Not Overwrite User State

> **Source:** comment at `coach_screen_live.ex:225-226` — "THESE ARE THE CLOBBER
> BUG ORIGINALLY. Elixir guards them because it owns :status and knows when
> NOT to overwrite it." (typo preserved in source: "CLobBER")
>
> **Why this matters:** This bug pattern affected **both platforms**, but
> mobile found the guard fix first and desktop never ported it.

---

## What the clobber bug is

Async platform callbacks (TTS done, STT state change, whisper result) arrive
asynchronously and may trigger **after the user has already moved on**. A
naive handler that blindly assigns the callback state overwrites the
**correct current state** with a stale one.

### Example — STT callback clobbers Feedback

```
1. User taps Start → status = "speaking"
2. TTS finishes → status = "recording"
3. User speaks, then taps Over → status = "scoring" → controller.submit() → status = "feedback"
4. ... 300ms later ...
5. MobSpeech emits {:speech, :state, :idle}  ← old callback from step 3
6. Naive handler assigns status = "ready"  ← CLOBBERS the correct "feedback"!
```

User sees "Feedback (95% accuracy)" → blinks → "Ready" — the feedback vanishes.

### Example — TTS done callback clobbers next round

```
1. Feedback TTS starts → status = "speaking"
2. User impatience-taps Start → status = "recording" (new round)
3. ... 3 seconds later ...
4. Mob.Speech emits {:speech, :fallback_done}  ← old callback from feedback TTS
5. Naive handler assigns status = "ready"  ← CLOBBERS "recording"!
```

STT is already listening; the callback flips status back to Ready. Recording
UI disappears mid-speech.

---

## Mobile fix — guard_state function (proven)

Mobile's Elixir shell owns `socket.assigns.status`. The fix is a tiny guard:

```elixir
# coach_screen_live.ex line 261-267
defp guard_state(socket, new_status, allowed) do
  if socket.assigns.status in allowed do
    new_status
  else
    socket.assigns.status  # keep current state — don't clobber
  end
end
```

Every async callback calls guard_state with an **allowed transition set**:

```elixir
# {:speech, :state, :listening} — only valid if we're already recording
guard_state(socket, "recording", ["recording"])

# {:speech, :state, :processing} — valid during recording or scoring
guard_state(socket, "scoring", ["recording", "scoring"])

# {:speech, :fallback_done} (TTS finished) — valid only during speaking
guard_state(socket, "ready", ["speaking"])

# {:speech, :done} callback never fires — also guarded just in case
guard_state(socket, "ready", ["speaking"])
```

**Why Elixir owns this:** Status clobbering is a **platform orchestration**
concern, not a domain concern. Gleam `coach_controller` knows about sessions
and scores; it doesn't know about STT callback timing. So the guard lives
in the Elixir adapter layer.

---

## Desktop fix — same principle, different mechanism

Desktop plushie shell suffers from the **same clobber bug** but never got a
clean guard. The mechanism is different (plushie Actor receives AsyncEvent
tuples instead of Elixir handle_info), but the principle is identical:

**Any AsyncEvent handler that changes status MUST first check whether the
current Model state allows that transition.**

Current desktop has `drill_running` guard on every handler — but that's a
boolean master switch, not a transition guard. It prevents side effects after
Stop, but it does NOT prevent:

> ✘ User in Feedback → late STT AsyncEvent → handler fires → status flips

Desktop needs to port mobile's `guard_state` pattern to Gleam:

```gleam
// Proposed: platform adapter guard function
fn guard_status(current: CoachStatus, desired: CoachStatus, allowed: List(CoachStatus)) -> CoachStatus {
  case list.contains(allowed, current) {
    True -> desired
    False -> current
  }
}
```

But **do this only after mobile refactoring is complete** — desktop is deferred.

---

## When clobber bugs bite most often

| Callback | Source | Typical delay | Clobbers if user |
|----------|--------|--------------|------------------|
| `{:speech, :state, :idle}` | mob_speech | 1-2s after MobSpeech.stop | Already in Feedback or next round |
| `{:speech, :state, :processing}` | mob_speech | 1s after stop | Already submitted scoring |
| `{:speech, :fallback_done}` | Our timer | 3s after speak() | Already started recording next round |
| `AsyncEvent("stt", Ok)` | plushie whisper | 5-15s | Already Paused or in new round |
| `AsyncEvent("tts_speak", Ok)` | plushie voice.speak | 5-10s | Already Past speaking phase |

---

## Design principle

> **Platform callbacks are NOT authoritative about state transitions.**
> Only user actions and domain controller responses are authoritative.
> Platform callbacks report progress — they suggest transitions, they do not
> demand them.

Every handler for a platform callback must ask: **"Given where we are now,
does this callback's suggested transition make sense?"** If not, drop it.

---

## Files that reference this knowledge

| File | Line | Note |
|------|------|------|
| `coach_screen_live.ex` | 16 | First mention — "clobber feedback/showing states" |
| `coach_screen_live.ex` | 149 | "don't clobber feedback state, not a domain concern" |
| `coach_screen_live.ex` | 159 | "late :done must not overwrite them" |
| `coach_screen_live.ex` | 187, 191, 233, 238, 243 | guard_state call sites |
| `coach_screen_live.ex` | 225-226 | THE CLOBBER BUG ORIGINALLY comment |
| `coach_screen_live.ex` | 261-267 | guard_state implementation |
| `coach_screen_live.ex` | 283-290 | finish_attempt also guards: `if status in ["recording", "scoring"]` |
