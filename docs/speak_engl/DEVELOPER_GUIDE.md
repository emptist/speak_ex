# Developer Guide — Gleam, BEAM, and mob for mobile apps

A practical guide for developers (and AI models) new to Gleam, the BEAM, and
the mob framework. Written from hard-won experience building `speak_engl` — a
voice coaching engine that runs as one Gleam/Elixir codebase on iOS and Android.

This is a living document. It will grow as the project evolves.

> **2026-12-09 status:** parts of this guide were written before the current
> material loader and coaching-loop audit. For the verified startup failure,
> real-asset limitations, current test/format baseline, and revised GDLTDD
> order, read [the Mob review](MOB_REVIEW_2026-12-09.md) first.
> Historical statements about desktop verification, 3-second TTS fallbacks,
> and test counts must not override current source and device evidence.

---

## Table of contents

1. [The BEAM mental model](#the-beam-mental-model)
2. [Gleam in 5 minutes](#gleam-in-5-minutes)
3. [Project anatomy](#project-anatomy)
4. [CI-first development workflow](#ci-first-development-workflow)
5. [mob — BEAM apps on phones](#mob--beam-apps-on-phones)
6. [mob iOS builds on CI](#mob-ios-builds-on-ci)
7. [mob Android builds on CI](#mob-android-builds-on-ci)
8. [The Elixir shim pattern](#the-elixir-shim-pattern)
9. [Voice stack](#voice-stack)
10. [One-button coaching loop — auto-everything](#one-button-coaching-loop--auto-everything)
11. [Testing on real devices](#testing-on-real-devices)
12. [Troubleshooting and hard-won lessons](#troubleshooting-and-hard-won-lessons)
13. [Local development setup](#local-development-setup)

---

## The BEAM mental model

The **BEAM** is the Erlang virtual machine. Think of it as the JVM for
concurrent, fault-tolerant systems. Key ideas:

- **Processes** are ultra-lightweight (not OS processes). You can spawn millions.
  They communicate by message passing, not shared memory.
- **OTP** (Open Telecom Platform) is a set of libraries and design patterns
  built on BEAM processes: supervisors, GenServers, applications. It's the
  "standard library" for building reliable systems.
- **Hot code loading** — you can push new code to a running BEAM node without
  stopping it. mob uses this to push updated Gleam/Elixir code to a phone
  without rebuilding the native app.
- **The BEAM runs multiple languages.** Erlang is the original; Elixir adds
  modern syntax and metaprogramming; Gleam adds static types. All three compile
  to BEAM bytecode and interoperate seamlessly.

**Why this matters for mobile:** mob embeds the entire BEAM VM inside an iOS or
Android app. Your Gleam code runs *on the phone*, not on a server. The native
shell (Swift/Kotlin) handles the screen and sensors; the BEAM handles the logic.

## Gleam in 5 minutes

Gleam is a statically typed language that compiles to Erlang (BEAM) or
JavaScript. It's designed for the BEAM but feels modern — no runtime exceptions,
exhaustive pattern matching, no `null`.

```gleam
// Types — model your domain until invalid states are unrepresentable
pub type Phrase {
  Phrase(id: String, text: String, translation: String, language: Language)
}

pub type Score {
  Score(accuracy: Float, missing: List(String), extra: List(String))
}

// Functions — always return a value, no side effects unless explicit.
// Simplified: the real scorer also expands contractions (I'm == I am) and
// counts repeated words; see src/speak_engl/scoring.gleam.
pub fn score_attempt(target: String, attempt: String) -> Score {
  let target_words = tokenize(target)
  let attempt_words = tokenize(attempt)
  let matched = lcs_length(target_words, attempt_words)
  Score(
    accuracy: int.to_float(matched) /. int.to_float(list.length(target_words)),
    missing: multiset_difference(target_words, attempt_words),
    extra: multiset_difference(attempt_words, target_words),
  )
}

// Pattern matching — the compiler enforces you handle every case
case plan.feedback {
  Some(feedback) -> render_feedback(feedback)
  None -> render_placeholder()
}
```

**Key Gleam concepts:**
- `pub` makes things public; without it, they're module-private
- `////` = module doc, `///` = item doc (functions, types)
- No `null` — use `Option(a)` which is `Some(value)` or `None`
- No exceptions — use `Result(value, error)` which is `Ok(value)` or `Error(err)`
- **FFI** (Foreign Function Interface) — call Erlang/Elixir with `@external`
- Compile target: `erlang` (BEAM bytecode) or `javascript` (JS modules)

**For a complete reference,** see `docs/gleam-thinking-core.md` (~326 lines) —
the distilled language guide we use for all Gleam work.

## Project anatomy

```
gleam.toml                   — domain core manifest (name, target, core deps)
src/speak_engl/               — domain core, platform-free
  content.gleam               — Phrase, Lesson, Scenario
  scoring.gleam               — word-level scoring (accuracy, missing, extra)
  conversation.gleam          — Session, CoachPlan, plan_for, next_turn
  coach_controller.gleam      — the one coaching state machine (pure)
  ui_command.gleam            — 9 commands every shell executes (contract)
  coach_ui.gleam              — shared CoachStatus + status_from_commands + build_feedback_tts
  language.gleam              — Language + BCP-47 tags
  wire.gleam                  — JSON encode/decode
test/                         — core gleeunit tests (83 tests, all pass)

platforms/
  coach_spike/                — mob shell (the only Mix project)
    mix.exs                   — app :coach_spike; mob, mob_speech, mob_dev
    mob.exs                   — plugins and platform permissions
    gleam.toml                — speak_engl={path}, mob
    src/coach_spike.gleam     — bootstrap start/0
    src/speak_engl/
      coach_screen.gleam      — thin adapter over coach_controller
      mob_bridge.gleam        — MobSocket FFI
    lib/speak_engl/
      app.ex                  — Mob.App entry point (Elixir macro shim)
      coach_screen_live.ex    — Mob.Screen shim (THE ONE Elixir file)
    lib/coach_spike/bootstrap_bridge.ex
    mix/tasks/compile.gleam.ex — :gleam compiler task
    ios/                      — native shell, committed to git

.github/workflows/            — CI (test, mob-build, mob-ios, mob-android)
docs/                         — reference docs, screenshots, this guide
```

### Why two packages?

`src/speak_engl/*` is the product: pure Gleam, no idea whether it runs on iOS
or Android. The shell under `platforms/coach_spike/` only translates its
output into platform calls. They're **path dependencies** — no copying.

> **Desktop (plushie) was abandoned 2026-12-02.** The Mob framework exposes
> native iOS APIs (AVSpeechSynthesizer, AVAudioPlayer, SFSpeechRecognizer)
> as cancelable NIFs. Plushie uses shell commands (`os:cmd say`) that cannot
> be killed. Mobile shell needs zero guard flags; desktop needed three.
> See `docs/ARCHITECTURE_DESIGN.md` for the full capability gap analysis.

### How Gleam and Mix are joined

`mob_dev` packages `_build/<env>/lib/*/ebin`, but `gleam build` writes to
`build/<env>/erlang/*/ebin`. The `:gleam` compiler task declared in
`platforms/coach_spike/mix.exs` bridges the two:

1. run `gleam build`
2. add each Gleam ebin directory to the compiler code path
3. mirror the Gleam `.beam`/`.app` files into `_build/<env>/lib/<pkg>/ebin`
   (OTP/Elixir apps staged by Gleam are filtered out, since Mix owns them)

That removes the old `ERL_LIBS=build/dev/erlang` requirement and the manual
`cp *.beam` step from the deploy recipe.

## CI-first development workflow

This project was developed entirely without local BEAM tools — everything builds
and tests on GitHub Actions. This is a valid and productive workflow:

```
1. Edit Gleam code locally (any editor)
2. git commit && git push origin dev-continue
3. CI runs test.yml automatically (core + mobile + desktop)
4. Check results: gh run list or the Actions tab
```

**Why CI-first works:**
- No local toolchain setup needed (Gleam + Erlang + Elixir + Zig + Android SDK
  is a lot of software)
- Tests run on clean environments every time
- Cross-platform builds (Ubuntu for Android, macOS for iOS) without multiple machines
- The `gh` CLI makes triggering and reading workflows fast

**Available workflows:**

| Workflow | Trigger | What it does |
|----------|---------|--------------|
| `test.yml` | push + PRs | Core 83 Gleam tests + mobile (coach_spike) Gleam tests |
| `mob-build.yml` | push + PRs | gleam test + gleam build + mix compile + module verification |
| `mob-ios.yml` | push + PRs | mob iOS simulator build + deploy + screenshot |
| `mob-android.yml` | push + PRs | mob Android APK build (Zig + NDK + Gradle → APK artifact) |

**Trigger any workflow:**
```sh
gh workflow run test.yml
gh workflow run mob-build.yml
gh workflow run mob-android.yml
gh run list                       # see recent runs
gh run view <run-id> --log-failed # see what broke
gh run download <run-id> -n mob-android-apk  # download the APK
```

**Lock files:** `manifest.toml` (each Gleam package) and
`platforms/coach_spike/mix.lock` are tracked in git. That pins exact dependency
versions across runs, so CI builds what developers build. If you add a
dependency, commit the regenerated lock file with the change.

## mob — BEAM apps on phones

**mob** (hex: `mob`, GitHub: `GenericJam/mob`) is a framework that embeds the
BEAM VM inside native iOS and Android apps. Production-proven: AirCartMax is
published on both App Store and Google Play using mob.

```
Traditional mobile app:          mob app:
┌──────────────────┐            ┌──────────────────┐
│ Swift/Kotlin     │            │ Swift/Kotlin      │
│ (all the logic)  │            │ (thin native shell│
│                  │            │  screen + sensors)│
└──────────────────┘            ├──────────────────┤
                                │ BEAM VM           │
                                │ (Gleam/Elixir     │
                                │  all the logic)   │
                                └──────────────────┘
```

**How it works:**
1. `mix mob.new my_app --ios --android` generates a project with native shells
2. `mix mob.install` downloads the pre-built OTP runtime for each platform
3. `mix mob.deploy --native` does a Zig cross-compile of BEAM + OTP + NIFs into
   a native app, installs it on a device/emulator, and pushes your BEAM files
4. After the first `--native` build, `mix mob.deploy` (without `--native`) does
   a fast push — just your updated BEAM files, no recompile

**mob is Elixir-based.** You write screens in Elixir (or Gleam via the
[Elixir shim pattern](#the-elixir-shim-pattern)). mob provides:
- `Mob.Screen` — lifecycle callbacks (mount, render, handle_info)
- `Mob.UI` — UI components (text, button, image, sheet, etc.)
- `Mob.Speech` — text-to-speech (on-device, no plugin)
- `Mob.App` — app entry point + navigation declaration
- Socket assigns — reactive state (like LiveView)

**mob_new** is a separate Mix archive for project generation + deployment:
```sh
mix archive.install hex mob_new --force
```

## mob iOS builds on CI

Proven in `mob-ios.yml` (round 4). The pipeline:

```
GitHub Actions (macos-latest runner)
  ├── Install: Erlang, Elixir, Gleam, rebar3 (setup-beam action)
  ├── Install: Zig 0.17.0 (pip install ziglang==0.17.0)
  ├── Boot iOS simulator (iPhone 17 Pro)
  ├── mix mob.new coach_spike --ios
  ├── mix deps.get && mix compile
  ├── mix mob.install        ← downloads pre-built OTP runtime for iOS
  ├── mix mob.deploy --native ← Zig cross-compiles BEAM+OTP → CoachSpike.app
  │                             installs on simulator, pushes 518 BEAM files
  └── Screenshot uploaded as artifact
```

**Key facts:**
- Requires **macOS runner** (Xcode + simulator)
- Zig 0.17.0 exactly — mob rejects other versions
- `mix mob.install` must run before first deploy (downloads OTP runtime)
- First build (`--native`) takes ~5 min; subsequent pushes are seconds
- Bundle ID: `com.ex.coach`

## mob Android builds on CI

Proven in `mob-android.yml` (round 13, after 12 iterations). The pipeline:

```
GitHub Actions (ubuntu-latest runner)
  ├── Install: Erlang, Elixir, Gleam, rebar3 (setup-beam action)
  ├── Install: Zig 0.17.0 (pip install ziglang==0.17.0)
  ├── Install: Android NDK (sdkmanager --install "ndk;27.2.12479018")
  ├── Free disk: remove dotnet, graalvm, system-images (~10GB freed)
  ├── Add adb to PATH ($ANDROID_HOME/platform-tools)
  ├── Boot Android emulator (API 30, x86_64, swiftshader)
  ├── mix mob.new coach_spike --android
  ├── mix deps.get && mix compile
  ├── mix mob.install
  ├── mix mob.deploy --native  ← Zig cross-compiles for Android ABIs (~13 min)
  │                               Gradle builds debug APK
  │                               deploys to emulator
  └── APK uploaded as artifact (app-debug.apk → CoachSpike-debug.apk)
```

**Key facts and hard-won lessons:**
- Requires **Ubuntu runner** (Android SDK pre-installed)
- **Zig 0.17.0 on Ubuntu:** `pip install ziglang==0.17.0` works; find it with:
  `python3 -c "import ziglang; import os; print(os.path.dirname(ziglang.__file__))"`
- **NDK not pre-installed.** Use full path:
  `$ANDROID_HOME/cmdline-tools/latest/bin/sdkmanager --install "ndk;27.2.12479018"`
- **`adb` must be on PATH.** Without it, mob skips Android build silently.
  Add: `echo "$ANDROID_HOME/platform-tools" >> $GITHUB_PATH`
- **Disk cleanup essential.** Remove dotnet, graalvm, system-images before emulator boot.
- **`GITHUB_PATH` only takes effect in the next step.** Split into separate steps.
- **`android-emulator-runner` splits multi-line scripts.** Write to a `.sh` file first.
- **Zig native compile takes ~13 minutes** on CI. Total workflow ~20 min.
- APK output: `android/app/build/outputs/apk/debug/app-debug.apk`

## The Elixir shim pattern

Gleam can't use `use Mob.Screen` because `use` is an Elixir macro that generates
code at compile time. The solution: a thin Elixir `.ex` file that does the macro
expansion and delegates every callback to typed Gleam functions.

```
┌─────────────────────────────────┐     ┌──────────────────────────────┐
│  coach_screen_live.ex (Elixir)  │────▶│  coach_screen.gleam (Gleam)  │
│  use Mob.Screen                 │     │  mount, handle_speak,        │
│  mount → delegates to Gleam     │     │  handle_listen, handle_submit│
│  render → builds mob UI tree    │     │  handle_next, format_feedback│
│  handle_info → routes events    │     │  (all domain logic)          │
└─────────────────────────────────┘     └──────────────────────────────┘
```

The shim handles three things Gleam cannot:
1. **Macro expansion** — `use Mob.Screen` (the whole reason it exists)
2. **UI tree construction** — mob expects `%{type: _, props: _, children: _}`
   maps with atom keys, natural in Elixir but awkward in Gleam
3. **Platform wiring** — routes native tap events and speech callbacks, calls
   `Mob.Speech` for TTS

**What stays in Gleam:**
- All domain logic (scoring, phrase advancement, session state)
- The shared `coach_controller` state machine and the `UiCommand` list it emits
- All socket assigns (the data that drives the UI)

**FFI details:**
- `mob_bridge.gleam` has the opaque `MobSocket` type and one `assign` function
- String→atom key conversion uses `atom.create` from `gleam_erlang` (pure Gleam)
- No `.erl` FFI files needed — eliminated in favour of pure Gleam
- The only non-Gleam source files are three `.ex` files in `lib/` (the app shell,
  the coaching screen, and the bootstrap bridge)

## Voice stack

mob provides a complete voice stack — no separate Swift or Kotlin voice code:

| Capability | Module | Notes |
|------------|--------|-------|
| **TTS** | `Mob.Speech` | `AVSpeechSynthesizer` on iOS — NIF, async, **cancelable via `stop_speaking()`**. `{:speech, :done}` callback on finish. |
| **STT** | `mob_speech` plugin | `SFSpeechRecognizer` on iOS — built-in pause detection → `.final` callback when user stops talking. No manual Over button needed. Must call `MobSpeech.stop()` explicitly after `.final` — iOS continuous recognizer doesn't auto-stop. |
| **mp3** | `Mob.Audio` | `AVAudioPlayer` on iOS — NIF, **cancelable via `stop_playback()`**. `{:audio, :playback_finished}` callback. |

All three are cancelable instantly. This is why mobile shell is simpler than
desktop — no guard flags needed.

## Course/book/lesson selection and one-button coaching loop

Mount loads only the five lesson IDs returned by
`coach_screen.featured_lesson_ids/0`. The pure `course_browser` adapts the loaded
RES `content.Course` into **Courses → Medical English Lessons → Coach**. The
six specialty books belong to the Medical English catalog and are switched on
the Lessons screen through Mob's native action sheet; there is no BookList
navigation location. MSK/GAS/CAR/DER/GEN are visibly not bundled in this build;
missing or unreadable RES content is unavailable rather than a demo lesson.
New Concept English and English 900 are Available soon. The shared
`content.Course -> Lesson -> Phrase` model is unchanged.

Mob row indices are resolved only against the currently displayed rows.
`Location` retains stable `course_id`, `book_id`, and `lesson_id` values. The
shell pushes each next screen with its immutable browser, and popping restores
the parent socket. `mix.exs` must copy the same five stems; an ExUnit contract
compares the two allowlists. Do not call the unrestricted catalog loader from
the app mount.

The Courses screen renders native cards. The whole available card emits
`{:open_course, course_id}`; unavailable cards have no tap handler and no toast.
Course opening is navigation only, not training Start. Do not derive lesson
completion or `BookProgress` from opening a course or lesson.
`course_progress/2` deduplicates the lessons actually loaded for the course on
this device, intersects them with the supplied completed lesson IDs, and uses
that on-device total as its denominator. The shell currently supplies `[]`
until the record boundary exists. The later journal/progress design requires
Session/Turn IDs and timestamps, MainLine/Jumped origin, durable records, and
completion only for the appropriate main-line session. Review scheduling and
comprehensive scores are computed from those verified records, not from
navigation counts or Start/Pause activity.

While `drill_active` is true, `handle_back/1` returns `{:stay, socket}` and the
in-app Back handler ignores the tap. Pause and Lesson Complete clear activity;
Back before Start or after Pause is allowed. Mob 0.9.42 routes iOS edge-pan and
other system Back gestures through this callback. Physical gesture verification
remains a separate device checkpoint; host tests are not device proof.

The user is one-handed (cooking, washing dishes). After choosing a lesson,
**ONE TAP** starts the round and the app drives everything else automatically.

```
▶ Start → human mp3 plays to completion → TTS ("Please repeat")
  → TTS done → auto-STT start (MobSpeech.listen)
  → User speaks → pauses → iOS pause detection fires .final callback
  → MobSpeech.stop → Gleam submit → feedback TTS (accuracy + hint)
  → Feedback TTS done → Mob.Speech.speak(feedback) with :tts_context=:feedback
  → {:speech, :done} context=:feedback + :pending_auto_advance=true
  → Gleam auto_advance → next round (mp3 + TTS) → full circle
  → ... repeats till :complete
  → ⏸ Pause — ANY TIME — stop_speaking + stop_playback + MobSpeech.stop + cancel timers
```

**Button behavior uses explicit drill activity plus status**:
- before Start, after Pause, and after Lesson Complete → ▶ Start where applicable
- `drill_active == true` → ⏸ Pause for speaking, recording, scoring, listening,
  feedback, and a platform-error return to `:ready`

This narrow activity flag does not implement R3's explicit `:paused` phase,
generation fencing, durable resume, or interruption recovery.

**How auto-advance works (Gleam contract):**

| UiCommand | Who emits | Who consumes |
|-----------|-----------|--------------|
| `StartTts` | `coach_controller.speak()` | shell → speaks immediately, or marks phrase TTS pending while a human clip is playing |
| `PlayAudio(src)` | `coach_controller.speak()` | shell → resolves and plays the file path; completion starts deferred phrase TTS or listening |
| `StartStt` | `coach_screen.handle_listen()` wrapper | shell → `MobSpeech.listen()` |
| `StopStt` | `coach_controller.stop()` | shell → `MobSpeech.stop()` |
| `TtsFinished` | `coach_controller.tts_done()` | shell → `status_from_commands` → `:listening` |
| `AudioFinished` | `coach_controller.audio_done()` | shell → `status_from_commands` → `:listening` |
| `ShowFeedback` | `coach_controller.submit()` | shell → `Mob.Speech.speak(feedback_text)` + `:tts_context=:feedback` |
| `AutoAdvance` | `coach_controller.submit()` (when another phrase remains) | shell → assign `:pending_auto_advance=true` |
| `LessonComplete` | `coach_controller.submit()` (last phrase) | shell → `:complete`, no auto-advance |
| `RoundReady` | `coach_controller.start()` or `submit("")` | shell → `:ready` |

**Important:** `coach_controller.tts_done()` emits `[TtsFinished]` ONLY — no
`StartStt`. The shell owns the "TTS done → auto-STT" transition (mirrors
desktop's `on_tts_done` shell handler). This keeps Gleam domain free of
platform timing concerns.

**For the full implementation detail,** see `docs/COACHING_LOOP_PARITY_AUDIT.md`.

## Testing on real devices

### iOS device (Mac + Xcode)

Requires Xcode with a valid Apple Developer signing profile.

**One-time setup:**
```sh
brew install gleam elixir          # Zig via: pip install ziglang==0.17.0
mix archive.install hex mob_new --force
```

**Connect your iPhone:**
1. Open Xcode → **Settings → Accounts** → add your Apple ID
2. Connect iPhone via USB (or enable wireless debugging)
3. On the phone: **Settings → Privacy & Security → Developer Mode → On**
4. Trust the device in Xcode: **Window → Devices and Simulators**

**Build and deploy:**
```sh
cd platforms/coach_spike            # the only Mix project in the repo
mix deps.get && mix compile         # runs `gleam build` via the :gleam compiler
mix mob.install                     # download OTP runtime for iOS (once)

mix deploy --native --ios --device <UDID>   # first build (~5 min)
mix deploy --ios --device <UDID>            # subsequent pushes (seconds)
```

Bundle ID: `com.ex.coach`

Mob runtimes and app staging use the git-ignored `.tmp/mob-cache/` directory at
the repository root by default (`MOB_CACHE_DIR` overrides it). This keeps
cache failures inspectable and repairable without touching `~/.mob`. The
`copy_assets` preflights the five allowlisted lessons and copies only their
transcripts/splits. It does **not** recursively clear `priv/assets` or cached
Mob runtimes, so unrelated files are preserved. Removing a lesson from the
allowlist therefore does not purge old generated files automatically; any
cleanup of those specific files needs separate review. Mob 0.9.42 uses numbered
BEAM version directories rather than the old shared staging path.

If native signing fails with `errSecInternalComponent`, first test signing a
scratch file with the same identity. If that also fails, the problem is local
private-key/keychain authorization, not the app entitlements or provisioning
profile. Run the deploy from an interactive Terminal and approve the macOS
keychain prompt; do not disable keychain or system security protections.

**On the iOS simulator (no signing needed):**
```sh
cd platforms/coach_spike
xcrun simctl boot "iPhone 17 Pro"
mix deploy --native --ios
xcrun simctl io booted screenshot screenshot.png
```

### Android phone (Mac + USB)

You only need `adb` (~5 MB) on your Mac — no Android Studio, no Gradle, no SDK.

**One-time setup:**
```sh
brew install android-platform-tools   # installs adb
```

**On your phone:**
1. **Settings → About phone** → tap **Build number** 7 times (unlocks Developer options)
2. **Settings → Developer options** → enable **USB debugging**
3. Connect phone to Mac via USB
4. Tap **Allow** on the phone to authorize your Mac

**Install the APK from CI:**
```sh
gh workflow run mob-android.yml           # trigger the build (~20 min)
gh run list --workflow=mob-android.yml    # find the run
gh run download <run-id> -n mob-android-apk
adb install CoachSpike-debug.apk
adb shell am start -n com.ex.coach/.MainActivity
```

**Useful adb commands:**
```sh
adb devices                              # verify connection
adb logcat -s CoachApp                   # view app logs
adb shell screencap -p > screenshot.png  # take a screenshot
adb uninstall com.ex.coach    # remove the app
```

### Browser (master branch only — legacy, removed)

The browser voice client was removed on this branch. It exists on old branches.
See `.git log --all` for history.

## Troubleshooting and hard-won lessons

### Gleam

| Issue | Solution |
|-------|----------|
| `gleam build` needs `escript` | Erlang/OTP must be installed (escript is part of Erlang) |
| `gleam format` drift | Run `gleam format` before committing |
| `charlist` vs `String` | Gleam strings are binaries; Erlang uses charlists. Use `gleam_erlang` |
| Atom creation | Use `atom.create` from `gleam_erlang` — pure Gleam, no `.erl` FFI needed |

### mob

| Issue | Solution |
|-------|----------|
| `Mob.UI.text("hello")` fails | Takes a props map: `Mob.UI.text(text: "Hello")` |
| `start_root` fails on headless BEAM | Expected — needs `mob_nif.so` (only on devices/simulators) |
| mob skips Android build silently | `adb` not on PATH. Add `$ANDROID_HOME/platform-tools` |
| NDK sysroot not found | Install NDK: `sdkmanager --install "ndk;27.2.12479018"` |
| Emulator won't boot on CI | Free disk space first (remove dotnet, graalvm, system-images) |
| `use Mob.Screen` from Gleam | Impossible — use the Elixir shim pattern |
| `--native` deploy: `permission denied` copying `Elixir.*.beam` | A stale copy of an OTP application (`elixir`, `eex`, `logger`, `mix`) may be in `_build/dev/lib`; mob stages it with its `0444` mode and then cannot overwrite it. Confirm `_build/dev/lib` has no such dirs and that `:code.lib_dir(:elixir)` points at your Elixir install before changing the cache. In this workspace, Mob staging is under `.tmp/mob-cache/otp-ios-device-*/coach_spike`; inspect it before deleting anything. Details: [Bug 11](docs/MOB_IOS_PHYSICAL_DEVICE_LESSONS.md) |

### CI / GitHub Actions

| Issue | Solution |
|-------|----------|
| `GITHUB_PATH` changes don't work | Only takes effect in the *next* step, not the current one |
| `emulator-runner` script breaks | Each line runs separately; write complex logic to a `.sh` file |
| `sdkmanager: command not found` | Use full path: `$ANDROID_HOME/cmdline-tools/latest/bin/sdkmanager` |
| Zig version mismatch | mob requires exactly 0.17.0. Ubuntu: `pip install ziglang==0.17.0` |
| `ziglang` pip package — zig not on PATH | Find with: `python3 -c "import ziglang; ..."` and add that dir |

## Local development setup

> **Note:** This project was built CI-first with no local BEAM tools. Local
> setup is optional — everything works on GitHub Actions.

### macOS (Apple Silicon — recommended)

```sh
# One command installs Gleam + Erlang + rebar3
brew install gleam

# For mob development, also install Elixir + Zig
brew install elixir zig
mix archive.install hex mob_new --force

# Verify
gleam --version    # should show 1.19.x
elixir --version   # needed for mix mob.* commands
zig version        # must be 0.17.0
```

Then in the project:
```sh
# Domain core (Gleam, always build first)
gleam build --warnings-as-errors
gleam test
gleam format --check && gleam format

# Mobile shell (the only platform)
cd platforms/coach_spike
mix deps.get
mix compile --warnings-as-errors   # runs `gleam build` first via :gleam compiler
gleam build --warnings-as-errors    # Gleam adapter verification
gleam test                           # mobile shell tests
mix deploy --ios --device <UDID>    # iPhone
mix deploy --native --ios           # simulator
```

#### BEAM VM tuning — user-level, not project-level

Gleam deliberately keeps a single `gleam` command surface — no Makefile, no
shell wrappers, no toml keys for BEAM flags. BEAM tuning belongs in
`~/.zshenv`, where **all** zsh shells inherit it automatically:

```sh
# ~/.zshenv — add once, benefits every BEAM app
export ERL_AFLAGS="+S 4:4 +SDcpu 2:2 +SDio 4"
```

Defaults on 8-core Mac: `+S 8:8 +SDcpu 8:8 +SDio 10` = **26 BEAM threads**.
Leave half for the OS:

| Flag | Default | Tuned | Purpose |
|---|---|---|---|
| `+S n:n` | 8 | 4 | normal schedulers |
| `+SDcpu n:n` | 8 | 2 | dirty CPU NIFs (MobSpeech, etc.) |
| `+SDio n` | 10 | 4 | ports |

Scheduling binds (`+sbt`, `+stbt`, `+sct`) — **macOS does not support any
of them**. All 9 `BindType` values either refuse to start (`+sbt`) or silently
fall back to `unbound` (`+stbt`). Linux-only.

Verify:
```sh
erl -noshell -eval 'io:format("sched=~p cpu=~p io=~p~n",[system_info(...)...]), init:stop().'
# → sched=4 cpu=2 io=4
```

Source: [erl_cmd.html (OTP 29)](https://www.erlang.org/doc/apps/erts/erl_cmd.html)

### macOS (Intel)

Homebrew no longer provides pre-built bottles for Intel Macs (Tier 3). Options:
- `brew install --build-from-source gleam` (slow, needs Rust toolchain)
- Download the pre-built Gleam binary from GitHub releases (`x86_64-apple-darwin`)
  and place in `~/.local/bin/`
- Use the ARM MacBook for local development, Intel Mac for editing only

**Note:** bare Gleam without Erlang can't compile BEAM-target projects. It can
scaffold new projects (`gleam new`) and format code (`gleam format`).

---

*Last updated: 2026-12-02 (mobile-only). Desktop abandoned. Added One-button
coaching loop section. See docs/ for permanent knowledge base.*
