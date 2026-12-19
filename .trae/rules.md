# speak_ex Project Rules

## Identity

Pure Elixir + Mob app for English conversation coaching.
No Gleam. No dual-language toolchain.
Single toolchain: Mix + ExUnit + Credo.

## Core Principles

- Domain modules live in `lib/speak_ex/`. Pure domain never imports `Mob.*`.
- Screens are Mob.Screen shell modules — they bridge domain and native rendering.
- All persistence is ETF (`:erlang.term_to_binary` / `:erlang.binary_to_term`), append-only. No database.
- `binary_to_term` must be wrapped in a safe decode that validates ETF magic byte 131 and catches bad input. Never call it directly.

## Build & Deploy

- Zig **exactly 0.17.0** — `mix mob.doctor` requires this version pin.
- First deploy to a new iPhone: `mix mob.provision` then `mix mob.deploy --native`. Subsequent deploys: `mix mob.deploy` only (BEAM hot push, no native rebuild).
- Device must be **unlocked with screen on** before deploy. `mix mob.deploy` fails silently on locked devices.
- USB device enumeration needs `libimobiledevice` ideviceinfo. Wireless: `xcrun devicectl list devices`.
- iOS Info.plist **must** declare BOTH `NSSpeechRecognitionUsageDescription` and `NSMicrophoneUsageDescription`. Missing either = voice features silently dead.
- Mob cache: `.tmp/mob-cache/` (gitignored, auto-managed).

## Mob Framework Pitfalls

- Mob.Screen MUST handle `{:permission, capability, :granted | :denied}` events. Missing handler → `FunctionClauseError` at boot.
- Text colors use atom tokens (`:primary`, `:secondary`). Hex strings are silently ignored → invisible text.
- `MobSpeech.stop/1` is mandatory. iOS speech recognition has no auto-end-on-silence; without explicit stop, final transcription never arrives.
- Mob `padding` / `corner_radius` take numbers or official tokens only — maps or spacing tokens crash native layer.
- No non-Mob `border` attribute. Use `border_color` + `border_width`.
- `mob_mishka` (Picker, tabs, combobox, …) is the UI component plugin for composites. Mob core has no native picker.

## iOS Sandbox

- No `:os.cmd` calls. iOS sandbox has no shell. Use BEAM `File` module for all filesystem work.
- `File.ls!/1` returns Erlang charlists. Convert with `:unicode.characters_to_binary/1` before Elixir String ops.

## Product Behavior

- **Three-step picker**: Course → Book → Lesson. Each step is a separate screen. Start only after all three.
- **Zero-tap after Start**: TTS plays → auto-VAD-listen → learner speaks → STT result → TTS instructor feedback → auto-next-phrase. Only manual Stop/Pause interrupts this.
- **StudyHistory persists**: resume to the exact last (book, lesson, phrase) across app restarts. Track per-lesson progress, not per-book.
- **Button contract**: Start button triggers new session or resume. Stop kills all background processes and resets to Ready. Pause halts platform IO but preserves all domain and selection state — Resume continues from current phrase.
- **Silence timeout**: 5 seconds wall-clock (`System.monotonic_time(:millisecond)`). Never ffmpeg chunk-count based.
- **Teacher prompt**: "Listen → repeat →" pinned at screen top as the user instruction.
- **UI text**: all hardcoded copy is English. No Chinese strings in code.

## Elixir Conventions

- `@moduledoc` on every domain module. `@doc` on every public function.
- Use typed structs with `@enforce_keys` instead of loose maps or strings for status values (e.g. `:ready`, `:speaking`, `:listening`, `:feedback`, `:complete`).
- `with` / `case` exhaustively handle all Result-like paths. No hidden `:error` branches.
- Credo + ex_slop configured in `.credo.exs`. Run `mix credo suggest` before commits.
- `mix compile --warnings-as-errors` is a hard gate. No commits with warnings.

## Commit & Workflow

- Small, focused commits — one logical unit per commit. Push only on explicit request.
- Read the relevant `deps/mob/guides/*.md` before touching Mob APIs. Use `h Mob.Module.function/arity` in IEx for runtime docs.
- Documentation-led TDD (GDLTDD): write types and module docs first, skeleton with `IO.inspect/0` placeholders, let compiler list every gap, write ExUnit tests, then fill bodies.
