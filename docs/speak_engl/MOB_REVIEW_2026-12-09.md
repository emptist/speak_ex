# Mob App Review and Verified Baseline — 2026-12-09

Scope: current `mob-app-redesign` work, shared Gleam domain, `platforms/coach_spike`
Mob shell, material pipeline, project documentation, and physical iPhone deployment.
This review is a checkpoint before further GDLTDD work, not an implementation commit.

Evidence labels:

- **VERIFIED LOCAL** — command or source inspection established the fact on this Mac.
- **VERIFIED DEVICE** — observed on the physical iPhone during this review.
- **HYPOTHESIS** — plausible from source or history, but not yet proven on device.
- **BLOCKED** — the required external condition prevented verification.

## 1. Executive verdict

The domain tests are mostly healthy, but the application is **not ready for course
selection, progress persistence, or further feature work**. The current launch path
can crash while parsing all bundled transcripts, and the audio path is wrong even
when parsing succeeds. The coaching-loop orchestration also needs an explicit
serial/round identity model before Pause, interruption, or zero-touch behavior can
be trusted.

Do not start Transaction A yet. First complete:

1. **R0 — material loading and path correctness.**
2. **R1 — physical-device launch/log baseline and native asset validation.**
3. **R2 — one complete real-lesson attempt with verified event ordering.**
4. **R3 — explicit Pause/Resume and stale-callback handling.**
5. **P, J, then A** from the revised plan.

No product source was changed during the initial review. The separately
approved R0 implementation is recorded in section 10.

## 2. Repository and test baseline

**VERIFIED LOCAL**

- Branch: `mob-app-redesign`; HEAD `0c49ba6` (`feat(mobile): transcript-driven
  scanner + curated bundle (46M)`).
- The only pre-existing untracked file at review start was
  `docs/SESSION_LOG_2026-12-09.md`.
- Toolchain: Gleam `1.19.2`, Erlang/OTP `29`, Elixir `1.20.4`, Mob `0.9.27`,
  `mob_speech 0.1.1`, `mob_dev 0.7.31`, `audio_splitter 2.0.2`, Zig `0.17.1`.
- Root after `gleam clean`:
  - `gleam build --warnings-as-errors`: passed.
  - `gleam test`: **83 passed, 0 failures**.
  - `gleam format --check src test`: **failed** for
    `src/speak_engl/coach_ui.gleam` and `test/coach_controller_test.gleam`.
- Mobile Gleam package:
  - build and tests: **11 passed, 0 failures**.
  - format check: **failed** for
    `platforms/coach_spike/src/speak_engl/coach_screen.gleam`.
- `mix compile --warnings-as-errors`: passed.

The old claim that all gates were green therefore needs qualification: behavioral
tests passed, but the formatting gate did not.

## 3. Critical findings

### C1 — Two UTF-16LE transcripts crash real course loading

**VERIFIED LOCAL AND VERIFIED DEVICE**

`material_scanner.scan_asset_pairs/2` reads every `.txt` file as a Gleam `String`
and passes it to the parser without validating encoding:

- `platforms/coach_spike/src/speak_engl/material_scanner.gleam:181-195`
- `src/speak_engl/transcript_parser.gleam:45-48`
- `src/speak_engl/transcript_parser.gleam:143-148`

`string.replace/3` assumes valid UTF-8. A direct call to
`material_scanner.load_courses("priv/assets")` crashed with `MatchError` from
`:string.bin_search_str_1` while processing a UTF-16LE BOM binary beginning
`<<255, 254, ...>>`.

`file --mime-encoding assets/transcripts/*.txt` measured:

- 251 `us-ascii`;
- 19 `utf-8`;
- 2 `utf-16le`: `RES0002.txt`, `RES0054.txt`.

All 272 transcripts are parsed eagerly at mount through
`coach_screen.initial/0` → `initial_from_base/1` → `load_courses/1`
(`platforms/coach_spike/src/speak_engl/coach_screen.gleam:30-57`,
`platforms/coach_spike/lib/speak_engl/coach_screen_live.ex:124-135`).
Thus two bad files can prevent the entire UI from mounting; per-lesson isolation
does not exist.

The five curated transcripts are valid UTF-8. Excluding only the two UTF-16 files,
270 transcripts parsed locally in about **2.22 seconds** in the Mix/BEAM probe,
producing 6 courses, 270 lessons, and 22,269 worthy phrases. This number is a
host measurement, **not** an iOS launch-time measurement.

**Required direction**

- Decode supported external encodings at the filesystem boundary, or fail that
  lesson with a typed material error; never allow one transcript to abort all
  course discovery.
- Decide and test the source-material policy for UTF-16LE BOM input. Preserve the
  original assets; do not mass-convert user source files as an unrequested cleanup.
- Add a regression using an actual UTF-16LE BOM fixture and a mixed batch with
  one malformed/unreadable lesson.
- Replace the vacuous real-assets test that accepts the demo fallback as success
  (`platforms/coach_spike/test/coach_screen_test.gleam:83-96`).

### C2 — Audio resolution drops the `assets/` path segment

**VERIFIED LOCAL; RUNTIME ROOT VERIFIED DEVICE**

The loader stores paths such as:

- `split/RES0142/turn_0048.mp3` when a manifest exists;
- `audio/<stem>.mp3` otherwise
  (`src/speak_engl/material_loader.gleam:141-164`,
  `platforms/coach_spike/src/speak_engl/material_scanner.gleam:183-195`).

Bundled assets actually live under `priv/assets/split/...` because
`copy_assets!/1` copies into `priv/assets`
(`platforms/coach_spike/mix.exs:58-97`).

The shell resolver:

```elixir
defp resolve_audio_path("assets/" <> rel) do
  Path.join([Application.app_dir(:coach_spike), "priv", rel])
end

defp resolve_audio_path(other) do
  Path.join([Application.app_dir(:coach_spike), "priv", other])
end
```

at `platforms/coach_spike/lib/speak_engl/coach_screen_live.ex:576-586`
drops or omits the `assets/` prefix. For `split/RES0142/turn_0048.mp3`, it checks
`priv/split/...`; the file exists at `priv/assets/split/...`.

Local probe:

- current join: `_build/dev/lib/coach_spike/priv/split/RES0142/turn_0048.mp3` — missing;
- with `assets` retained: `.../priv/assets/split/RES0142/turn_0048.mp3` — exists.

The device run resolved the scanner root successfully to
`<Documents>/otp/coach_spike/priv/assets`; therefore `priv_directory` discovery
works in this dev build despite Mob's general flat-directory warning. The
`MOB_BEAMS_DIR` fallback is still worth supporting for other layouts, but it is
not the proven startup defect. The remaining proven defect is the relative
`assets/` mapping in the audio resolver.

**Required direction**

Create one platform-owned asset-root resolver and share its root between
scanning and playback, using `MOB_BEAMS_DIR` when present and normal application
priv discovery on host. Return a typed “missing asset” result for playback
rather than silently attempting an invalid path. Test relative-path mapping on
host and log the resolved root plus one known clip on device.

### C3 — `PlayAudio` and `StartTts` are executed concurrently

**VERIFIED SOURCE**

For a phrase with audio, `coach_controller.speak/1` emits
`[PlayAudio(source), StartTts]`
(`src/speak_engl/coach_controller.gleam:109-127`).
`translate_side_effects/2` reduces over the list and calls both
`Mob.Audio.play` and `Mob.Speech.speak` immediately
(`coach_screen_live.ex:61-87`).

This contradicts the required serial order recorded in
`.planning/design-goals.md:31-34,100-101`: recorded clip → teacher prompt → STT.
The audio-finished handler does not start the pending TTS; it explicitly waits
for speech completion while status is `:speaking`
(`coach_screen_live.ex:252-265`).

**Required direction**

Keep command generation in Gleam, but model the platform queue explicitly.
Either:

- domain emits one present-run command with an ordered sequence and the shell
  advances after each completion/failure; or
- shell owns a per-run queue while Gleam owns phrase/round decisions.

Choose the smallest design that makes the impossible overlap state unrepresentable
and test the command transition table. Do not “fix” this with another sleep.

### C4 — TTS fallback changes status but does not start STT

**VERIFIED SOURCE**

The 15-second fallback at `coach_screen_live.ex:174-181` only assigns
`:listening`. The real `{:speech, :done}` phrase path performs
`handle_tts_done`, `handle_listen`, and `MobSpeech.listen`
(`coach_screen_live.ex:196-219`). Therefore, if `:done` is lost and the fallback
fires, the UI can say “Listening” without a microphone session. It also leaves
the original `:tts_timer` reference in assigns and does not mark the transition
so a late `:done` cannot start a second listener.

The old 3-second claim in `docs/IOS_MOBILE_TEST_GUIDE.md:245-250` and
`.planning/design-goals.md:198-211` conflicts with current Mob documentation:
`deps/mob/lib/mob/speech.ex:52-79` now promises exactly one end event per queued
utterance. That old observation may be version/build-specific; it must not be
treated as a current universal fact.

**Required direction**

Use one idempotent “phrase prompt finished” transition. A real completion and a
timeout for the same prompt generation must have the same effect; late duplicates
must be ignored. Measure actual callback behavior on device before selecting a
timeout duration.

### C5 — Pause is still Reset, contrary to the approved design

**VERIFIED SOURCE**

`pause_all/1` calls `@gleam.handle_stop`, resets status to `:ready`, clears
pending feedback/context, but does not preserve an explicit paused status or
resume intent (`coach_screen_live.ex:410-442`). The only tap handler maps
`:pause` to this reset (`:166-172`), and `:speak` always calls
`coach_controller.speak/1`.

The approved requirement is Pause preserves lesson/session/index and Start
resumes the current phrase (`.planning/design-goals.md:93-113`). The old
`ready_to_run` and physical-cancel decisions in project memory are not present
in this source tree; no such boolean or generation model exists under `src/`.

**Required direction**

Introduce a typed drill run status/generation at the adapter boundary, preserve
domain state on Pause, cancel IO, invalidate stale callbacks, and make Resume
call `speak` for the same `CoachState`. Decide explicitly whether a final STT
result racing Pause is discarded or submitted; current code can accept it if
status remains `:recording` or `:scoring` before reset.

### C6 — Zero-touch STT endpoint detection is not implemented

**VERIFIED SOURCE**

The shell schedules only a 60-second absolute safety cap when listening starts
(`coach_screen_live.ex:84-90,183-189`). Partial transcripts are logged without
recording a timestamp or resetting a silence timer
(`coach_screen_live.ex:307-310`). There is no other silence/endpoint timer in
the current screen.

MobSpeech 0.1.1 documents that `:processing` occurs when the app calls
`MobSpeech.stop/1`, and that iOS ignores the Android-only `silence_ms` option
(`deps/mob_speech/lib/mob_speech/session.ex:12-18,124-131`,
`deps/mob_speech/lib/mob_speech/engine/platform.ex:33-45`,
`deps/mob_speech/priv/native/ios/mob_speech_nif.m:284-293`).
Therefore the README/design statement that iOS pause detection automatically
produces `.final` cannot be relied on for this plugin/version. Without an explicit
endpoint policy, a learner can finish speaking and remain in Recording until
the 60-second cap.

R2 must measure partial-event timing and implement a single endpoint policy:
reset a silence deadline only on meaningful new partials, use BEAM real-time
timestamps rather than event counts (`System.monotonic_time/1` is suitable for
a deadline), stop once after the deadline, and make Pause invalidate that
timer. Choose the threshold from real utterances, not from the old desktop
chunk-count logic.

## 4. High-priority correctness and architecture issues

### H1 — Empty transcripts leave the user at Start, not in a retry loop

`coach_controller.submit/2` returns `[RoundReady]` for empty text
(`coach_controller.gleam:160-168`), and the shell sets `:ready`. The user must
tap Start again. That may be acceptable, but it contradicts the zero-tap goal
if the intended behavior is automatic retry. Existing tests pin `RoundReady`;
the product decision should be made explicitly before changing it. Do not
silently turn it into an automatic loop.

### H2 — Feedback can be interrupted by the visible Start button

The shell renders Start for `:feedback` (`coach_screen_live.ex:531-534`) even
while feedback TTS is speaking. Tapping it starts a new prompt; `Mob.Speech.speak`
queues utterances rather than replacing them (`deps/mob/lib/mob/speech.ex:79-80`),
and the shared `:tts_context` is overwritten. This can produce overlapping/queued
teacher and feedback speech and misattribute completion callbacks.

The button policy must derive from the actual run phase and prompt generation.
Scoring currently hides the button; ready/complete/feedback behavior needs one
consistent state table.

### H3 — Course choice is accidental, not curated for the first lesson

Courses are grouped by category and sorted by stem; `initial_from_base/1`
selects `list.first(courses)` then its first lesson
(`material_loader.gleam:94-124`, `coach_screen.gleam:41-56`). Category sorting
puts `CAR` before `GAS`, `GEN`, `MSK`, `RES`, etc. The first lesson is therefore
`CAR0001`, which has no bundled split audio. The five curated `RES` directories
do not guarantee a native-speaker clip on the first screen.

The five curated lessons themselves load successfully when passed alone:
276 phrases total, all with split audio annotations:

- RES0109: 63;
- RES0112: 41;
- RES0142: 46;
- RES0198: 63;
- RES0207: 63.

Local bundle measurement: `priv/assets` 46 MB, 272 transcripts, five split
manifests, 354 turn clips.

For the next device smoke test, explicitly select one known curated lesson or
temporarily make the development entry lesson deterministic through the adapter.
Do not build a picker just for this purpose.

### H4 — Source speaker labels are currently reinterpreted as clinical roles

`audio_splitter 2.0.2` defines independent `SpeakerA`/`SpeakerB` types and maps
`D|d|A|a` to `LabelDoctor(SpeakerA)`, `P|p|B|b` to `LabelPatient(SpeakerB)`
(`build/packages/audio_splitter/src/audio_splitter/dialogue_types.gleam:16-62`).
`transcript_parser.parse_speaker_line/1` uses that mapping
(`transcript_parser.gleam:125-140`).

This conflicts with the recorded project rule that source `D` and `P` labels
must be preserved as identifiers and are not necessarily Doctor/Patient
semantics. The current implementation does not preserve the original label
string. Before adding book/progress/review semantics, define the boundary:

- preserve source labels exactly in the material model;
- map to application roles only where a specific course supplies that mapping;
- never infer a learner's role merely from `D` or `P`.

This is a domain-design task with tests, not a string-renaming cleanup.

### H5 — New commands can be silently ignored by the Elixir reducer

**VERIFIED SOURCE**

`coach_ui.status_from_commands/2` is exhaustive over `UiCommand` in Gleam, but
`translate_side_effects/2` ends with `_cmd, sock -> sock`
(`coach_screen_live.ex:111-115`). Unknown or newly added commands therefore do
not force an Elixir compile error and can produce no platform action. The README
and `coach_ui` module comments claiming cross-language compile-time
exhaustiveness were inaccurate; the README wording has been corrected.

The shell needs a tested command-to-effect matrix, including a failing/logged
development path for an unrecognized command where feasible. Do not replace the
Gleam exhaustive match with a catch-all.

### H6 — Persistence proposals in the old plan use nonexistent APIs

The existing plan's Phase J examples call `gleam/io.write_file`,
`io.file_exists`, `io.read_file`, `io.delete_file`, `gleam/os.get_time`, and
`generate_uuid` as if available. The installed `gleam_stdlib 1.0.5` module does
not provide those file functions, no `gleam_time`/`simplifile` dependency is
locked, and no UUID helper exists. `etf_codec.decode` is an unchecked external
call (`src/speak_engl/etf_codec.gleam:18-27`) and cannot safely claim to recover
from malformed or version-mismatched files.

For future persistence:

- research and add a maintained package with `gleam add`, after checking official
  docs and Hex; or use a small verified BEAM file boundary in the platform adapter;
- inject a clock or use a verified OTP timestamp external with a documented type;
- define a versioned on-disk envelope and typed decode/migration errors before
  storing user progress;
- store durable records under `Mob.Storage.dir(:app_support)` or `:documents`,
  not a guessed current directory
  (`deps/mob/lib/mob/storage.ex:42-48`).

## 5. Device deployment evidence

Timestamp note: the review uses the session date **2026-12-09** in its filename.
The host shell and device logs reported **2026-12-11 04:34 CST** during the
native deployment; both dates are retained rather than rewriting evidence.

### Attempt 1 — phone unavailable

**VERIFIED LOCAL**

Initially `xcrun devicectl` showed the physical iPhone
`<PHYSICAL_DEVICE_ID>` as `unavailable`; launch failed with CoreDevice
error 4016. `mix deploy --native ...` stopped at:

```text
** (Mix) No connected device matched "00008030-001570D90EA3802E".
```

After the owner connected and unlocked the phone, `idevice_id -l`,
`devicectl`, and `mix mob.devices` all saw it as an available physical device.

### Attempt 2 — native build cache/Hex failure

**VERIFIED LOCAL**

The native command reached signing identity/profile detection, then failed:

```text
** (Mix) removing stale host ssl/crypto BEAM
~/.mob/cache/otp-ios-device-d199a49a/coach_spike/crypto.app failed:
permission denied
```

During dependency resolution, Hex 2.7.0 also crashed persisting
`~/.hex/cache.bin` with `{:error, :eacces}`. Direct shell write probes to both
`~/.hex` and the Mob staging directory succeeded, and ownership/mode appeared
normal with `com.apple.provenance` present. This matches the previously recorded
sandbox/provenance pattern, but the precise denial mechanism was not traced.
`crypto.app` was absent when inspected afterward, suggesting partial cleanup.

The provisioning profile in use expires **2026-12-16** and targets
`974M85JNL5.com.ex.coach`; it was not expired at review time.

### Attempt 3 — native install succeeded; root screen crashed

**VERIFIED DEVICE**

`HEX_OFFLINE=1` did not change the reproducible `crypto.app` error. After moving
the 95 MB regenerable directory
`~/.mob/cache/otp-ios-device-d199a49a/coach_spike` to a temporary backup
(leaving the OTP runtime in place; the backup was deleted after this evidence
was transcribed), the native command completed:

- signed `CoachSpike.app` and installed it on the iPhone;
- pushed 204 BEAM files;
- reported deployment and app restart;
- CoreDevice listed `CoachSpike com.ex.coach 1.0`.

A separate `devicectl process launch --terminate-existing` returned
“Launched application”, but the process was absent after 10 seconds. Pulling
the app container produced all `mob_diag_a/b/c/d` files and
`mob_diag_beams_dir.txt`, proving the native runtime linkage and BEAM entry path.

Actual device values:

```text
otp_root = <Bundle>/CoachSpike.app/otp
beams_dir = <Documents>/otp/coach_spike
scanner base_path = <Documents>/otp/coach_spike/priv/assets
```

`beam_stdout.log` showed Mob steps 1–5, plugin startup, then:

```text
[error] [mob] root screen SpeakEngl.CoachScreenLive failed to start
** (Mob.CrashReport.Redacted) MatchError
  :string.bin_search_str_1/4
  :string.replace/3
  src/speak_engl/transcript_parser.gleam:147
  src/speak_engl/material_loader.gleam:131
[error] [mob] ending the app process so the next launch starts fresh
```

This is the same crash reproduced on host with the UTF-16LE input. It confirms
C1 on hardware and disproves the earlier hypothesis that `mob_beam.m` was not
linked. No UI, audio playback, STT, or coaching round could be tested in this
build because mount fails before the root screen exists.

### Black-screen hypothesis correction

The earlier suspicion that `mob_beam.m` was omitted because
`ios/Provision.xcodeproj/project.pbxproj` lacks it is **not supported**. That
Xcode project is generated by `mix mob.provision` for provisioning only.
`ios/build_device.zig:11-21` explicitly lists `mob_beam.m`, `AppDelegate.m`, and
`beam_main.m`, and `AppDelegate.m:53-67,79-83` calls UI initialization and
starts the BEAM. Inspect the actual build log/binary and pull
`Documents/beam_stdout.log` before making further linking claims.

## 6. Documentation drift to correct

**VERIFIED SOURCE**

- `README.md:33-37` says nine UiCommand variants but lists ten names;
  `src/speak_engl/ui_command.gleam:20-45` has ten constructors.
- `README.md:45-55`, `DEVELOPER_GUIDE.md:100-131`, and
  `.planning/ROADMAP.md:39-63` describe old module/test states and a single
  596/601-line shell as “zero logic”; the shell owns substantial orchestration,
  timers, guards, and path resolution.
- `README.md:63-71` gives only `mix deploy`; the first/native and fast paths need
  explicit device commands and the `copy_assets` behavior.
- `README.md:84-102` indexes only a subset of the actual docs and omits the
  physical-device lessons and this review.
- `.planning/transaction-a-course-selection-plan.md` was based on the assumption
  that `priv/assets` was an empty shell and that `CoachPlan.retry` was not consumed.
  Both are now outdated: assets are copied and retry is present in
  `CoachState` and prompt construction.
- Phase P's assumption that an iOS interruption plugin must be researched is
  outdated. Mob already provides `Mob.Device.subscribe(:audio)` and
  `{:mob_device, :audio_interrupted}` / `{:audio_resumed}`
  (`deps/mob/lib/mob/device.ex:11-44,76-87`). The resumed event carries no
  should-resume flag in the public docs, so policy must be tested rather than
  assuming automatic resume is always appropriate.
- `.planning/design-goals.md:292-298` still requires desktop verification.
  Desktop is abandoned; remove that gate from current execution instructions.
- `docs/IOS_MOBILE_TEST_GUIDE.md:3-7` links to a missing
  `docs/REVIEW_2026-11-14.md`.
- Several docs contain the owner's personal Apple ID and/or device UDID. These
  are already tracked; do not add them to new documentation. Future privacy
  cleanup should consider replacing them with placeholders, but rewriting
  history is not part of this task.

## 7. Security and dependency note

`mix deps.get` printed multiple Hex security advisories, including transitive
Phoenix/Plug/YamlElixir entries pulled through the Mob development/build
toolchain. This was not a complete audit and no dependency was changed.

Record this as a separate follow-up after the app boots: run `mix hex.audit`,
determine whether each advisory affects runtime, dev-only tooling, or generated
native/release tooling, and update deliberately with tests. Do not mix a broad
dependency upgrade into the material/loop repair commits.

No signing secrets were found by the tracked-file scan for common certificate,
key, keystore, provisioning-profile, or cookie suffixes. `.gitignore` retains
`.trae`; no ignore rule was removed.

## 8. Revised execution order and gates

### R0 — Material correctness and deterministic smoke lesson

Scope: encoding boundary, per-lesson failure isolation, one known curated
lesson, correct asset root mapping, formatting.

Gate:

- all existing plus new domain/adapter tests pass;
- mixed real-world fixture loads without one bad lesson killing all courses;
- a known curated phrase resolves to an existing local clip on host;
- no test accepts demo fallback when real assets were requested;
- `gleam build --warnings-as-errors`, `gleam test`, and format checks pass in
  both packages; `mix compile --warnings-as-errors` passes.

### R1 — Physical launch and path evidence

Current result: native deploy and log retrieval **succeeded**; process survival
and UI mount **failed at the confirmed C1 parser crash**. R1 remains open until
the app survives.

Gate:

- native deploy succeeds with the phone unlocked;
- process remains alive for at least 30 seconds;
- pull `beam_stdout.log`, `beam_stderr.log`, and `mob_diag_*`;
- record actual `priv`/`MOB_BEAMS_DIR`, selected lesson, phrase count, and one
  resolved clip path;
- no silent demo fallback during the real-asset smoke test.

### R2 — One complete real-lesson round

Gate:

- Start → clip → teacher prompt → microphone ready → transcript → scoring →
  feedback → next round occurs in that order;
- logs correlate each event with one round/generation;
- no overlapping clip/TTS/STT and no duplicate listener;
- Stop/Pause during each phase is tested only after the baseline round works.

### R3 — Pause/Resume and stale events

Gate:

- Pause preserves session index/turns/selection and cancels IO/timers;
- late completion/final/cancelled events cannot advance a paused or old round;
- Resume repeats the current phrase and does not restart the lesson;
- rapid Start/Pause/Start has no overlapping session;
- iOS interruption began/ended behavior is verified with `Mob.Device`;
- automatic resume follows the approved product policy and actual event payload.

### P/J/A — Later

Only after R0–R3:

1. durable session records and timestamps with a versioned schema;
2. per-course book/progress and review scheduling as a separate domain decision;
3. book-level selection UI and manual lesson jump;
4. automatic next-lesson progression and progress updates only on the approved
   origin/completion rules.

## 9. Immediate documentation usage

The authoritative next-step sequence is the revised section at the top of
`.planning/transaction-a-course-selection-plan.md`. The original Phase -1/0/P/J/A
text below it is retained as design history; its nonexistent APIs, stale file
claims, and desktop verification commands must not be copied into code.

## 10. R0 implementation result

**Status:** implementation, independent diff review, and host verification
complete; committed and pushed on `mob-app-redesign` (`57ae5ef`, `ec11902`,
`ad4e669`, `aeab623`). R1 redeploy is blocked at the named Mob staging cleanup
unless it succeeds from the owner's Terminal or an isolated cache.

Changed behavior:

- `material_scanner.decode_transcript/1` supports UTF-8, UTF-8 BOM, UTF-16LE
  BOM, and UTF-16BE BOM through OTP `unicode:characters_to_binary/3`.
  Malformed, incomplete, and unsupported (including UTF-32) input returns a
  typed `TranscriptEncodingError`.
- `load_courses_with_report/1` returns `MaterialReport(courses, issues)`.
  Each transcript is read and decoded independently; the compatibility
  `load_courses/1` wrapper logs skipped stems and returns usable courses.
- `local_audio_path/2` and `coach_screen.local_audio_path/2` preserve the
  `assets/` root segment. The Elixir shell stores the same `asset_base` used by
  the scanner, checks the resolved clip with `File.exists?/1`, and otherwise
  logs and continues to TTS.
- `mix.exs` now copies exactly the five transcripts matching the five curated
  split directories and fails the asset step if any is missing. The resulting
  `priv/assets` is about 44 MB and discovery starts at `RES0109`, not `CAR0001`.
- Removed the old test that accepted demo fallback as success. Added focused
  decoder, isolation, adapter-command, and path tests in
  `platforms/coach_spike/test/material_scanner_test.gleam`.
- Ran `gleam format` on the two pre-existing unformatted root files so the
  approved formatting gate can pass; their diffs are formatting-only.

Verified on host after the final changes:

- Root: `gleam build --warnings-as-errors`, **83 tests passed**, format check
  passed.
- Mobile: `gleam build --warnings-as-errors`, **21 tests passed**, format check
  passed.
- `mix compile --force --warnings-as-errors` passed. A non-forced compile can
  replay a stale undefined-function diagnostic after adding a Gleam export;
  the forced compile and direct BEAM export inspection confirmed the new API.
- Full `priv/assets` probe before narrowing the bundle: **6 courses, 272
  lessons, 0 issues**, including both real UTF-16LE files.
- Final curated bundle probe: **5 lessons, 0 issues**, first lesson `RES0109`
  with 63 phrases; `split/RES0109/turn_0000.mp3` resolved to an existing file.
- Independent follow-up probe: all **276** phrase audio references across the
  five curated lessons resolved to existing host files. The full root
  `assets/` catalog loaded **6 courses, 272 lessons, 0 issues** through the
  decoder; none of those 272 lessons parsed to zero phrases. This full-catalog
  result is not an iOS launch-performance or audio-completeness claim.
- Full-catalog audio audit: of **22,477** phrase references, **8,731** files
  existed and **13,746** were missing. Every missing reference was a legacy
  `audio/<stem>.mp3` whole-dialogue path; no `split/...` reference was missing.
  The missing whole-dialogue paths affected 157 lessons. The curated five are
  unaffected, and the shell falls back to TTS for a missing clip, but a future
  course picker must not label those lessons as having native audio.

Not yet verified after this implementation:

- physical-device mount and 30-second process survival;
- actual clip playback and path readability in the iOS sandbox;
- STT, event ordering, Pause/Resume, or interruption behavior.

The previous device build still crashes at C1. No claim of a successful R1
device run is made until the R0 build is deployed and its logs are retrieved.

### R1 deployment retry on 2026-12-12

**VERIFIED LOCAL**

- Two normal native deploy attempts stopped at `remove_stale_host_ssl` for
  `.../coach_spike/crypto.app: permission denied`, including one launched
  outside the command sandbox. On inspection, `crypto.app` did not exist.
- Deleting the staging directory was offered and declined by the owner. Do not
  delete it or repeat that attempted deletion without explicit approval.
- A copy of only the 246 MB OTP runtime was made at
  `/tmp/coach_mob_cache/otp-ios-device-d199a49a`, leaving `~/.mob` unchanged.
  With `MOB_CACHE_DIR=/tmp/coach_mob_cache`, the build passed the former
  cleanup point, compiled, linked, assembled `CoachSpike.app`, bundled OTP, and
  embedded the provisioning profile.
- Both isolated-cache attempts then stopped at code signing:
  `CoachSpike.app: errSecInternalComponent`. `security find-identity` showed
  one valid Apple Development identity, and the login keychain reported no
  timeout. No password or security setting was changed. This is consistent
  with a non-interactive keychain/signing authorization problem, but the
  precise native cause was not proven.

The remaining deploy step therefore needs the owner's own unlocked Terminal,
with any macOS private-key authorization prompt approved. From 2026-12-13, the
current command uses the project-local cache:

```sh
cd platforms/coach_spike
HEX_OFFLINE=1 mix deploy --native --ios --device "$DEVICE_ID"
```

The temporary `/tmp` cache has since been removed. On 2026-12-13 the project
default changed to the workspace-local `.tmp/mob-cache`; `MOB_CACHE_DIR` still
overrides it. The validated OTP runtime was copied there, and a deploy again
passed runtime setup, compilation, linking, and app assembly before the same
signing error. A minimal `codesign` probe on a plain scratch file with the same
identity also returned `errSecInternalComponent`, isolating the failure from
app entitlements and provisioning.

That deploy also exposed stale staging: `.tmp/mob-cache/.../coach_spike/priv/assets`
still had **272 transcripts** from the earlier full bundle while source and
`_build` priv each had five. Mob uses `rsync -a` without `--delete`. `mix.exs`
now removes only `otp-*/coach_spike/priv/assets` under the active cache after
validating the curated source bundle. A direct run removed all stale staged
transcripts/splits and preserved `priv/generated/mob_plugins.exs`. The next
deploy must confirm the staged and packaged transcript count is five before
using the device run as R0 evidence.

## 11. Five-lesson selector update — 2026-12-13

The stale R0 statements above about automatic `RES0109` startup and the original
five IDs are historical. Current behavior:

- Launch renders course selection. The learner then selects a course and a
  lesson before any coaching state is created. Back from coaching returns to
  the same lesson list; Back from lessons returns to courses.
- The only exposed IDs are `RES0102`, `RES0109`, `RES0142`, `RES0174`, and
  `RES0180`. Both `coach_screen.featured_lesson_ids/0` and the asset-copy task
  use this exact set; an ExUnit test compares them. The host report is one
  Respiratory course with five lessons and zero issues.
- `load_featured_courses/2` lists the transcript directory but reads only the
  five allowlisted transcripts. It does not call the unrestricted catalog
  loader. `mix copy_assets` produces five transcripts, five split directories,
  458 MP3s, and about 64 MiB. All 374 phrase audio references in those parsed
  lessons exist in the staged tree. Audio remains path-based; no MP3 bytes are
  loaded into memory.
- `[PlayAudio, StartTts]` no longer starts both speakers concurrently. The
  shell waits for the expected active path's playback completion/error, then
  starts phrase TTS. Stale paths, duplicate callbacks, and callbacks after
  Pause/Back are ignored. TTS completion retains the existing auto-STT path.
- Verification: 29 mobile Gleam tests, six ExUnit shell contracts,
  `gleam build --warnings-as-errors`, Gleam formatting, forced
  `mix compile --warnings-as-errors`, and Elixir formatting all pass.

The first selector build crashed in `mount/3` because `:os:getenv/1` received a
binary name. `642b7df` corrected the name argument. The next build reached
`step 5 => ok`, loaded the app-bundle asset root, and reported one course with
zero issues. Logs then showed `{:select, :courses, 0}` unhandled. Mob 0.9.27's
server re-emits row taps as `{:select, list_id, index}`, so `403b36f` fixes the
handlers to that shape. The same commit uses `os:getenv/2` with an empty
charlist default and converts the returned charlist to String, covering both
set and unset `MOB_BEAMS_DIR` values in ExUnit.

Device selection and actual clip/TTS/STT behavior still require fresh
interaction evidence; a successful mount is not a successful coaching round.

## 12. Three-level selection model — host verified, device blocked (2026-12-13)

The two-level behavior described in section 11 was superseded before device
acceptance by the owner's explicit **Course → Book → Lesson** correction. The
implementation in `b21412e` follows
`.planning/phases/01-course-selection/01-01-PLAN.md` and `01-02-PLAN.md`:

- The application course is Medical English. Its six books are RES, MSK, GAS,
  CAR, DER, and GEN, in that order, with clinical titles from the existing
  `material_loader.category_title/1`.
- Only nonempty loaded RES content is bundled. The other five books display
  `Not bundled` and open `No lessons are bundled for this book in this build.`
  Missing/empty RES is `Unavailable` with a separate load-failure message.
- Locations retain stable course/book/lesson IDs. Mob row indices are resolved
  only against the current rows. Each selection pushes a child socket with the
  next immutable browser; the parent remains unchanged for pop restoration.
- Lesson selection constructs the existing `Ready` coach state and pushes it;
  it does not call `handle_speak/1` or emit audio/TTS commands.
- `drill_active` keeps Pause available through platform-error status changes.
  Active Coach Back is blocked in both `handle_back/1` and the in-app handler;
  Pause and Lesson Complete release it. Mob was upgraded to 0.9.42 and
  mob_dev to 0.7.41 for the documented system-back callback.

Actual host results: **33 mobile Gleam tests**, **14 ExUnit contracts**,
**83 shared-core tests**, warning-free Gleam and forced Elixir builds, and clean
format checks. `mix copy_assets` plus a direct count verified five `.txt`
transcripts, five split directories, 458 MP3s, and 63.7 MiB.

**No new device result is claimed.** `xcrun devicectl list devices` showed the
physical iPhone `unavailable`, and the BEAM-only deploy stopped with
`No connected device matched ...` before compilation, signing, launch, or log
retrieval. Therefore the three-level appearance, row taps, push/pop restoration,
in-app Back, edge-pan blocking, and Pause-after-guard remain NOT TESTED on
hardware. The earlier `403b36f` mount evidence does not verify this changed UI.
Reconnect, unlock, and trust the iPhone, then resume at
`01-03-PLAN.md`; do not start an R2/R3 rewrite to avoid this incomplete device
checkpoint.

### 2026-12-14 — native launch and event-level selector evidence

The connected iPhone accepted the Mob 0.9.42 native build signed through the
owner's interactive Terminal. The previous `mob_nif:log` undefined-function boot
crash is gone. Fresh logs show one course, zero material issues, the five-lesson
asset root, and successful screen mount.

On-device Mob events verified Course → Books → Lessons → Coach, the six book
rows, CAR's empty state, five RES lessons with real phrase counts, Ready without
autoplay, Ready Back, Start/human-audio path selection, active in-app Back and
`Mob.Test.back/1` rejection, Pause release, and three successful pops back to
Course. Screenshots confirm the visible books, lessons, Ready, Speaking/Pause,
and paused states. ExUnit now totals 17 tests after three non-destructive asset
copy tests were added.

This is **not yet a complete physical gesture sign-off**: Mob coordinates do
not inject on physical iOS, so actual finger taps and the left-edge pan remain
for the owner to observe. `Mob.Test.back/1` proves the shared `handle_back/1`
decision, not the UIKit/SwiftUI edge recognizer. `Mob.Test.ui_tree/1` also
returns a native `badarg` on Coach while screenshots and remote assigns work;
no unverified product fix was made. R2 TTS/STT/scoring/auto-advance remains
unverified. See `01-03-SUMMARY.md` for the current checklist and asset-copy
safety change `a5917db`.
