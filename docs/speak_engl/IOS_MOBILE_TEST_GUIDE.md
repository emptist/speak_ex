# Mob iOS Physical Device Testing Guide

> **Partly superseded (2026-11-14).** The device-verification results still
> hold, but the setup section is stale: the mob project is checked in at
> `platforms/coach_spike` (no `/tmp` scaffold or copying), Zig is pinned to
> 0.17.0 via `pip install ziglang==0.17.0`, and the bootstrap is written in
> Gleam. Current review: [docs/REVIEW_2026-11-14.md](docs/REVIEW_2026-11-14.md).

> Date: 2026-11-10 — **v3, full end-to-end verified** on iPhone SE 2 (豆浆先生, iOS 27.0.1)
> with mob 0.9.27 + mob_new 0.6.17 + mob_dev 0.7.31 + mob_speech 0.1.1.
>
> This document covers **both**:
> 1. Booting a fresh mob scaffold on iOS (scaffold smoke test)
> 2. **Wiring a Gleam domain core onto that scaffold** (the real goal)
>
> v1 was written against official docs only. v2 was written before any live
> device test. **v3 reflects actual physical-device results** — everything marked
> ✅ below was proven to work on this iPhone.

---

## Architecture context

This project (speak_engl) proves a **dual-platform architecture**:

```
Gleam Domain Core    (pure functions, no UI/I/O)
  content.gleam      — Phrase, Lesson, demo_lesson
  conversation.gleam  — Session, CoachPlan, scoring flow
  scoring.gleam       — accuracy %, missing words, hint
         ↓  BEAM compilation (same .beam format)
    ┌────┴────┐
    ↓         ↓
 plushie    mob iOS
 (pure       (Elixir adapter:
  Gleam)      use Mob.App, use Mob.Screen)
```

The mob iOS path is **platform adapter 2** (plushie desktop was adapter 1).
The Gleam domain core runs **unchanged** on both. This document validates
adapter 2 end-to-end.

---

## Prerequisites

| Item | Requirement | Verified |
|------|-------------|----------|
| Host | macOS | ✅ |
| Xcode | **15+** | ✅ Xcode 27.2 works |
| Elixir | **1.19+** | ✅ 1.20.4 works |
| iPhone iOS | **13+** (iOS 16+ for Developer Mode) | ✅ iOS 27.0.1 |
| Apple Developer account | **Free** (7-day profile; re-run `mix mob.provision`) | ✅ jigme0023@icloud.com (free) |
| Zig | **0.17.0 exactly for Mob 0.9.42** | ✅ Official 0.17.0 tarball verified on 2026-12-14; the old 0.17.1 note below applies only to Mob 0.9.27 |

---

## Step 1: Install toolchain

```sh
# Elixir / Erlang
brew install elixir

# Zig 0.17.0 — current Mob releases reject other versions in doctor.
# The project's CI uses: pip install ziglang==0.17.0
# On macOS, an official versioned tarball can be used without replacing a
# global Homebrew Zig; put its directory first on PATH for the deploy.

# mob_new — scaffold generator (global archive)
mix archive.install hex mob_new --force

# Verify
zig version          # 0.17.0
elixir --version     # 1.19+
mix archive.list     # shows mob_new-0.6.x
```

## Step 2: Xcode setup

```sh
sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
sudo xcodebuild -runFirstLaunch
```

Sign in: **Xcode → Settings → Accounts → [+]**

## Step 3: Create scaffold

**Outside** the speak_engl repo — mob needs its own `ios/` SwiftUI shell and
`mix.exs`. The speak_engl repo provides the Gleam domain core, which we overlay
in Step 7.

```sh
cd /tmp
mix mob.new coach_spike --ios
cd coach_spike
mix deps.get
mix mob.install     # download iOS OTP runtime (~200 MB)
mix mob.doctor      # check toolchain
```

**mob.doctor notes from live test:**
- Zig 0.17.1 vs 0.17.0 ❌ → **safe to ignore**, `brew install zig` is fine
- OTP runtime download may fail from sandbox/corporate network → **browser
  download** works: find `otp-ios-device-d199a49a` tag on mob GitHub releases,
  download the `.tar` (browser auto-gunzips `.gz`), place at
  `~/.mob/cache/otp-ios-device-d199a49a/`

## Step 4: iPhone setup (one-time)

1. **Trust Mac** — USB → tap Trust on phone
2. **Developer Mode** — Settings → Privacy & Security → Developer Mode → ON
3. **Code signing** — `mix mob.provision`
   - Free Apple ID can't manually register UDID on Apple Developer Portal
   - **Solution**: Open Xcode, create a trivial new iOS project, build+deploy
     to the phone once. Xcode auto-registers the UDID. Then re-run
     `mix mob.provision` — it will succeed.

## Step 5: Plugin trust + STT prerequisites

```sh
# First-time plugin trust (mob 0.9.x signs plugins with ed25519)
mix mob.plugin.trust mob_speech
```

**iOS Info.plist must have BOTH keys** for STT to work:

```xml
<key>NSMicrophoneUsageDescription</key>
<string>CoachSpike uses the microphone for speech recognition.</string>
<key>NSSpeechRecognitionUsageDescription</key>
<string>CoachSpike uses speech recognition to transcribe your spoken practice attempts.</string>
```

> **Pitfall**: mob scaffold only generates NSMicrophoneUsageDescription. You
> MUST manually add NSSpeechRecognitionUsageDescription. Without it, STT
> silently sends `{:speech, :error, :permission}` or the iOS permission dialog
> never appears.

## Step 6: Deploy fresh scaffold (smoke test)

```sh
mix mob.deploy --native --ios --device 00008030-XXXXXXXXXXXX
```

Expected: default HomeScreen with mob's widget showcase. This is just the
scaffold's demo — **not** your app.

## Step 7: The mobile project is already in the repo

There is nothing to copy or overlay. The mob shell is checked in at
`platforms/coach_spike/` and consumes the domain core through a Gleam path
dependency:

```toml
# platforms/coach_spike/gleam.toml
[dependencies]
speak_engl = { path = "../.." }
mob = ">= 0.9.27 and < 1.0.0"
```

`mix.exs` declares a `:gleam` compiler task that runs `gleam build`, puts the
Gleam ebins on the code path and mirrors them into `_build/<env>/lib/*/ebin`.
Elixir therefore sees every Gleam module with no `ERL_LIBS`, and `mob_dev`
packages those beams for the device.

The Erlang bootstrap generated by the old `/tmp` scaffold
(`src/coach_spike.erl`) has been replaced by `src/coach_spike.gleam`.

## Step 8: Deploy and run

```sh
cd platforms/coach_spike

# Full native rebuild (first time, after Info.plist change, or after Zig/Xcode change)
mix deploy --native --ios --device 00008030-XXXXXXXXXXXX

# Fast BEAM push (only Elixir/Gleam code changed — seconds)
mix deploy --ios --device 00008030-XXXXXXXXXXXX
```

---

## Expected outcome — verified on 2026-11-10

| # | Criterion | Status | Evidence |
|---|-----------|--------|----------|
| 1 | App boots (no crash) | ✅ | 180 BEAMs loaded; status transitions visibly |
| 2 | Gleam domain compiles + loads on device | ✅ | content.gleam, conversation.gleam, scoring.gleam all beam'd |
| 3 | TTS produces speech | ✅ | `Mob.Speech.speak("Hello, how are you?")` audible |
| 4 | STT records partials | ✅ | 7x `{:speech, :partial, "..."}` events logged |
| 5 | STT final transcription | ✅ | After `MobSpeech.stop(socket)`, `{:speech, :final, "Hello how are you"}` |
| 6 | Gleam scoring runs | ✅ | `status="feedback"`, `accuracy="100%"` logged |
| 7 | Session threading across phrases | ✅ | index 0→1→2, three distinct scores (100%, 20%, 100%) |
| 8 | Lesson complete | ✅ | status="complete" after third phrase |
| 9 | Permission dialogs | ✅ | iOS asked for microphone + speech recognition |
| 10 | App terminates cleanly on reinstall | ✅ | No orphaned BEAM processes |

---

## Critical pitfalls — all verified the hard way

### 1. Mob.Screen text uses atom color tokens, NOT hex strings

```elixir
# WRONG — hex strings silently ignored, text INVISIBLE
text("Speaking...", 16, "#0066cc")

# RIGHT — atom tokens work
text("Speaking...", 16, :primary)
```

Known tokens from deps/mob source: `:primary`, `:gray_500`, `:on_surface`.

### 2. Continuous STT needs an explicit convergence policy

`MobSpeech.listen/2` remains a continuous recognizer. Historically the shell
called `MobSpeech.stop/1` manually and waited for:

```text
{:speech, :state, :processing} → {:speech, :final, text} → {:speech, :state, :idle}
```

The current shell refreshes a 5-second quiet timer from non-empty partials,
submits the latest transcript once, and stops recognition without waiting for
the plugin watchdog. A final or the no-speech safety path can also finish an
attempt. Every event is fenced by attempt reference; stale finals and idle
events must not submit twice or clobber Feedback with Ready.

### 3. `{:permission, capability, :result}` must be handled

`Mob.Permissions.request(socket, :speech)` sends a GenServer message back to
your screen. If you don't handle it → FunctionClauseError → crash loop → app
terminates.

```elixir
# EVERY Mob.Screen that requests permissions needs this:
def handle_info({:permission, _capability, _result}, socket) do
  {:noreply, socket}
end
```

### 4. Info.plist needs BOTH NSMicrophoneUsageDescription AND NSSpeechRecognitionUsageDescription

Scaffold generates only the microphone one. Add the speech recognition one
manually. Without it, iOS silently refuses STT — no permission dialog, no
useful error.

### 5. Tag TTS completions by utterance stage; retain a fallback

A historical Mob build produced audible speech without a `{:speech, :done}`
callback. The current 0.9.42/device path did deliver real `done` events for
Assistant, Teacher instruction, and feedback on 2026-12-15. Each utterance is
started from a stage forwarder, and completion is accepted only while that
stage reference is current. Bounded fallback timers remain for missing
callbacks, but a fallback must not be treated as proof that audio finished
naturally and must not advance a newer stage.

### 6. Zig 0.17.1 works; mob_doctor's strict version check is overly conservative

`brew install zig` → 0.17.1. Doctor shows ❌ against 0.17.0. Native deploy
succeeds anyway. Don't waste time installing an exact 0.17.0 tarball.

### 7. Free Apple ID: Xcode must deploy once before `mix mob.provision`

Apple Developer Portal won't let free accounts register UDIDs. Workaround:
Xcode GUI → new trivial iOS project → select phone → Run. Xcode auto-registers
the UDID. Then `mix mob.provision` succeeds.

### 8. `ERL_LIBS` was required for every mix command — now obsolete

Historically Gleam wrote beams to `build/dev/erlang/<pkg>/ebin/` while Mix only
looked at `_build/dev/lib/<pkg>/ebin/`, so every `mix` command needed
`ERL_LIBS=build/dev/erlang`. That is no longer true: the `:gleam` compiler task
in `platforms/coach_spike/mix.exs` runs `gleam build` and mirrors the beams into
`_build`, so plain `mix compile` / `mix deploy` work.

---

## Troubleshooting

### App crashes immediately on launch

Pull BEAM crash log:
```sh
xcrun devicectl device copy from --device <UDID> \
  --source Documents --domain-type appDataContainer \
  --domain-identifier <bundle_id> --destination /tmp/coach_logs
cat /tmp/coach_logs/beam_stdout.log | tail -50
```

For the current single log file, a precise copy is:

```sh
xcrun devicectl device copy from --device "$DEVICE_ID" \
  --domain-type appDataContainer --domain-identifier com.ex.coach \
  --source Documents/beam_stdout.log --destination /tmp/beam_stdout.log
```

The current CoachScreen timing lines contain `[CoachScreen] at=<wall-ms>` and
submit sources (`quiet`, `final`, `safety_cap`). The log is append-only across
app launches, so note the launch boundary before comparing rounds.

If pairing succeeds but Mob reports `device usb ip: no USB link-local IP`,
check whether the phone is reachable on its known Wi-Fi address. A development
launch through `xcrun devicectl` can supply Mob's normal
`DEVICECTL_CHILD_MOB_DIST_COOKIE` and `DEVICECTL_CHILD_MOB_NODE_HOST`
environment values; do not print or commit the cookie. Then connect to
`coach_spike_ios@<phone-ip>` through the usual distribution mechanism. This
is a discovery workaround, not a change to app behavior.

Most common causes from this session:
- Missing `handle_info({:permission, ...})` clause → FunctionClauseError
- Missing NSSpeechRecognitionUsageDescription in Info.plist → silent STT failure
- Missing bootstrap beam → deployer aborts (fast-deploy only; native --native skips check)

### `mix mob.deploy` fast push fails with "missing required application bootstrap"

Use `--native` flag for a full rebuild. Fast deploy validates the previous
staging and aborts if bootstrap beam path has changed.

### `mob.plugin.trust` required for native builds

mob 0.9.x sign plugins with ed25519. First time you activate a new plugin
(e.g. `mob_speech`), run `mix mob.plugin.trust mob_speech`. Without it, native
builds refuse with signature check failure.

### OTP cache corruption

Manual tar extraction left `~/.mob/cache/otp-ios-*` with wrong permissions.
mob_dev's cleanup (`File.rm_rf!`) then fails. Fix:
```sh
rm -rf ~/.mob/cache/otp-ios-*
```

---

## Done criterion (all verified)

1. ✅ App boots on physical iPhone with Gleam domain core loaded
2. ✅ TTS produces audible speech via Mob.Speech
3. ✅ STT records partial results and delivers final transcription
4. ✅ Gleam scoring engine runs: accuracy %, missing words, hint
5. ✅ Session state threads across multiple phrases
6. ✅ Lesson complete detection works
7. ✅ iOS permission dialogs handled without crash
