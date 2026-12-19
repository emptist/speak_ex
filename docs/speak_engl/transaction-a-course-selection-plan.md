# Mobile Implementation Plan — 前置修复 + Prompt Builder + Retry + Pause/Resume + Line 2 Journal + Transaction A

> **Audit source:** `docs/PLATFORM_LOGIC_PARITY_AUDIT_2026-12-03.md`
> **核心原则：** 所有决策必须同时支持两条业务线 —— Line 1（zero-tap interactive loop）+ Line 2（session journal / future features）
> **实施方法：** GDLTDD（文档领先 TDD）
> **前置条件：** 真机 iOS + Xcode console access + `mix mob.deploy` 可用

---

# Current Execution Revision — 2026-12-09

> **Read this first.** The detailed Phase -1/0/P/J/A sections below were written
> before the 2026-12-09 source/asset/device audit. They remain useful as design
> history, but their stale assumptions and nonexistent API examples are **not
> implementation instructions**.
>
> Verified evidence, exact file/line references, measurements, and device
> deployment errors: [MOB_REVIEW_2026-12-09.md](../MOB_REVIEW_2026-12-09.md).

## Repository Research Conclusions

- Core tests pass (83) and mobile adapter tests pass (11), but formatting fails
  in three Gleam files. Test success does not validate the real asset path.
- Real course loading currently parses all 272 transcripts at mount. Two
  UTF-16LE files (`RES0002.txt`, `RES0054.txt`) crash parsing before the UI can
  mount. One bad transcript can therefore disable every course.
- Audio paths produced by the loader are relative to `priv/assets`, while the
  Elixir resolver currently joins them under `priv` and drops `assets/`.
- The first automatically selected lesson is `CAR0001`, not one of the five
  curated `RES` lessons with bundled clips.
- `[PlayAudio, StartTts]` is executed concurrently, contrary to the required
  clip → TTS → STT sequence. The TTS timeout fallback changes status without
  starting STT and is not idempotent with a late completion event.
- Pause still resets domain state. No explicit paused status, run generation,
  stale-callback fence, or resume transition exists in the current source.
- Mob already provides audio interruption events and persistent-storage paths;
  no native interruption plugin or guessed storage API is needed.
- The phone became visible after reconnect/unlock. Native deployment then hit
  Hex cache and Mob staging permission errors before app installation. Current
  retry evidence is recorded in the review document.

## Implementation Order

Do **not** begin with Transaction A, session journaling, review scheduling, or
broad dependency upgrades. Land small, independently reviewable changes in this
order:

### R0 — Make the bundled material loadable and playable

Files/modules:

- `platforms/coach_spike/src/speak_engl/material_scanner.gleam`:
  decode file bytes at the boundary, report skipped lessons, and expose a
  testable relative-asset path mapping. Preserve the original source files.
- `src/speak_engl/transcript_parser.gleam`: only change if the verified encoding
  conversion belongs in the parser; otherwise keep UTF-8 parsing explicit and
  return a typed boundary error before calling it.
- `src/speak_engl/material_loader.gleam`: preserve exact source labels and
  existing turn/audio semantics; do not redesign roles in this step unless a
  failing test proves it blocks loading.
- `platforms/coach_spike/src/speak_engl/coach_screen.gleam` and
  `platforms/coach_spike/test/`: replace the demo-accepting real-asset test and
  cover mixed valid/invalid batches, UTF-16LE BOM input, and path mapping.
- `platforms/coach_spike/lib/speak_engl/coach_screen_live.ex`: use one verified
  asset root and stop treating a missing clip as a reason to emit an invalid
  path. Keep platform path resolution in the shell/adapter boundary.
- `platforms/coach_spike/mix.exs`: make the development bundle's transcripts
  match the five curated split directories so the first screen has a known
  audio-backed lesson. Full-catalog discovery/on-demand loading is a separate
  performance task.

GDLTDD sequence:

1. Update module `////` docs to name R0 and state READS/WRITES/error ownership.
2. Define the smallest typed load report/error shape. A bad lesson must be
   identifiable by stem and reason; one failure must not discard valid lessons.
3. Add documented signatures and `todo` skeletons; compile and read every new
   warning.
4. Write failing tests from real boundary cases: UTF-16LE BOM bytes, unreadable
   or malformed lesson, mixed batch, and `split/<stem>/turn_NNNN.mp3` mapping.
5. Fill one body at a time. Use official OTP/Gleam documentation before choosing
   an encoding conversion function; do not hand-roll UTF-16 decoding from memory.
6. Run both packages' build/tests/format gates and `mix compile
   --warnings-as-errors`.

Validation:

- a mixed fixture containing the two real UTF-16LE files plus curated lessons
  returns the curated lessons and two explicit issues instead of crashing;
- no test passes merely because demo content was selected;
- `split/RES0142/turn_0048.mp3` maps to an existing host file under the chosen
  asset root;
- `gleam build --warnings-as-errors`, `gleam test`, and
  `gleam format --check` pass in root and `platforms/coach_spike`;
- `mix compile --warnings-as-errors` passes.

Commit boundaries: (1) formatting only if needed, (2) encoding/isolation,
(3) asset root/path, (4) curated development bundle. Do not combine them with
Pause or selection work.

### R1 — Establish the physical-device baseline

1. Resolve only the named regenerable cache issue. Do not disable system
   protections or change security settings. If the staging error repeats,
   remove only `~/.mob/cache/otp-ios-device-d199a49a/coach_spike` after recording
   the command, leaving the OTP runtime intact.
2. With the phone unlocked and awake, run:

   ```sh
   cd platforms/coach_spike
   mix deploy --native --ios --device "$DEVICE_ID"
   ```

3. Verify the process survives at least 30 seconds and pull
   `beam_stdout.log`, `beam_stderr.log`, and `mob_diag_*` from the app container.
4. Record the actual runtime root, `MOB_BEAMS_DIR`, `:code.priv_dir` result,
   selected lesson id, phrase count, and resolved clip path.
5. Only after this evidence decide whether `MOB_BEAMS_DIR/priv` is needed as
   the physical-iOS fallback. Do not change the root speculatively.

### R2 — Verify one real coaching round and event ordering

Use the known curated lesson. Add concise correlated logs for round id, phase,
command, and platform callback. Verify clip completion, phrase TTS completion,
microphone/speech authorization and actual STT readiness, final transcript,
scoring, feedback, and auto-advance. Make phrase-prompt completion idempotent:
native completion and timeout for the same round must invoke the same transition
once. Add a command-to-effect matrix test so a new command cannot silently fall
through the Elixir reducer. Implement and verify the missing STT endpoint policy:
MobSpeech 0.1.1/iOS does not provide the assumed automatic silence final, and
the current screen has only a 60-second cap. Reset one silence deadline only on
meaningful new partials, use real time, stop once, and invalidate it on Pause.

The exact timeout must be based on measured device behavior. Mob 0.9.27 docs
promise an end event; the old “done never fires / fixed 3-second timer” note is
historical and must not drive a new fixed-delay design.

### R3 — Pause/Resume, interruption, and stale callbacks

Define the run phase/generation before editing the shell. Pause preserves
`CoachState`, lesson selection, index, turns, and retry state; cancels clip/TTS/
STT/timers; and invalidates late callbacks. Resume speaks the current phrase.
Rapid Start/Pause/Start and a final transcript racing Pause need explicit tests
and policy. Subscribe through `Mob.Device` for `:audio_interrupted` and
`:audio_resumed`; do not add a native plugin until measured behavior proves one
necessary.

### Later phases

Only after R0–R3 pass on device:

- **J:** versioned session records, clock boundary, typed storage errors, and
  durable timestamps; research packages with `gleam add` rather than using the
  nonexistent APIs in the old draft.
- **A:** book-level selection, per-course progress, explicit main-line/jump
  origin, and manual lesson navigation. Preserve source labels and define any
  course-specific clinical role mapping separately.
- **Review scheduling:** design from verified attempt records after the journal
  schema exists; it is not part of the content adapter's initial scope.

## Risks and Explicit Non-Goals

- Do not mass-convert or delete original transcripts/audio.
- Do not alter `.trae` ignore rules, signing protections, or system security
  settings.
- Do not update all Hex dependencies in the repair branch; advisories need a
  separate runtime-vs-build-tool assessment.
- Do not resume desktop work or require desktop verification.
- Do not infer that a green host test proves an iOS path or callback works.
- Do not claim physical-device success until installation, process survival,
  logs, and at least one real round have been observed.

**R0 result (reviewed, committed, and pushed):** implemented typed
decoding/issues, isolated transcript loading, shared asset-root path
resolution, five matching curated transcripts/splits, and non-vacuous
regression tests. Clean host gates pass: 83 core tests, 21 mobile tests, both
format checks, and forced `mix compile --warnings-as-errors`. Full-catalog host
loading passed with 272 lessons and zero issues; all 276 curated phrase clips
resolved to existing host files. The broader audio audit found 13,746 missing
legacy whole-dialogue references across 157 lessons, but no missing split
clips; the curated bundle is complete. See section 10 of
[MOB_REVIEW_2026-12-09.md](../MOB_REVIEW_2026-12-09.md).

**Selection update — 2026-12-13 (`bbb0174`, `d82adf1`, `3372b1e`,
`642b7df`; superseded later the same day):** this paragraph records the
**two-level** implementation at those commits. It is no longer the target or
current working-tree model. The owner clarified selection as **Medical English
course → six specialty books → lesson**. Current work is governed by
[`phases/01-course-selection/01-01-PLAN.md`](phases/01-course-selection/01-01-PLAN.md),
[`01-02-PLAN.md`](phases/01-course-selection/01-02-PLAN.md), and
[`01-03-PLAN.md`](phases/01-course-selection/01-03-PLAN.md): stable IDs,
BookList, real Mob push/pop, unbundled-book states, and active-drill Back guard.

The bounded asset and audio facts remain: mount calls
`load_featured_courses/2` for exactly `RES0102`, `RES0109`, `RES0142`,
`RES0174`, and `RES0180`; it never calls the unrestricted catalog loader.
`mix.exs` copies the same five stems, and an ExUnit contract compares the
allowlists. The staged tree contains 458 MP3s in five directories, 63.7 MiB on
the latest count; all 374 phrase audio references resolved in the earlier host
audit. MP3 bytes are not loaded into memory. Human playback precedes deferred
phrase TTS, and stale/duplicate/stopped clip callbacks are ignored in the shell
contracts.

**Current device gate:** the BEAM-only deployment succeeds with the
project-local isolated HOME. The first selector build reached `step 5` but
mount crashed because `os:getenv/1` received a binary instead of a charlist.
`642b7df` and `403b36f` correct both directions of the charlist environment
boundary and add unset/set probes. The device then mounted one course with zero
issues, but logs showed that real Mob row taps arrive as
`{:select, :courses, index}` / `{:select, :lessons, index}`. `403b36f` fixes
those handlers and adds an ExUnit routing test. A fresh launch/log retrieval
must establish selection before claiming R1. Native signing remains blocked by
`errSecInternalComponent`; use BEAM-only deployment for Gleam/Elixir/priv
changes and do not alter keychain or system security settings. R2 device
verification remains open for actual clip playback, TTS completion, STT
readiness/finalization, and feedback auto-advance. The existing 15-second TTS
fallback still changes status without invoking the same completion transition;
do not treat it as a verified substitute for `{:speech, :done}`.

**Three-level selection checkpoint — 2026-12-13 (implementation `b21412e`):**
plans 01-01 and 01-02 are host-green: 33 mobile Gleam tests and 14 ExUnit
contracts, plus 83 shared-core tests. The physical iPhone then showed
`unavailable`; `01-03` BEAM-only deploy stopped before compilation or launch
with `No connected device matched`. No three-level UI, push/pop, Ready, Back,
edge-pan, or Pause result is device-verified. Resume at
[`01-03-PLAN.md`](phases/01-course-selection/01-03-PLAN.md) after reconnecting
and unlocking the phone. R2/R3 remain separate and unexecuted for this build.

**Update 2026-12-14:** native rebuild and launch now pass, and the selector,
Ready, active in-app/system-back callback guard, Pause, and parent restoration
passed on-device event/state checks. Only the owner's physical finger tap and
left-edge-pan observation remains for selector gesture sign-off. Start reached
the first human-audio path and `:speaking`; this is not R2 completion because
TTS completion, STT, scoring, feedback, and auto-advance were not verified.
See [`01-03-SUMMARY.md`](phases/01-course-selection/01-03-SUMMARY.md).

---

## Historical Plan — superseded by the 2026-12-09 revision above

## 顶级设计原则（所有决策的约束条件）

### Principle 1：Zero-tap loop（最顶级）
点 Start 后，除主动点 Pause，全程零 tap。Teacher mp3+TTS 自动播放 → TTS 结束自动开 mic → 用户停说自动 finalize → submit → feedback TTS → AutoAdvance → 下一课零 tap。

### Principle 2：Pause ≠ Reset
**Pause**：cancel platform IO（mp3/TTS/STT），**保留 CoachState + session index + turn 历史 + selection 状态**，status 翻 `:paused`。
**Resume**：从 `coach_controller.speak(coach_state)` 继续当前 phrase → 回到子流程①。
**不能** reset 成从第一句重新开始。

### Principle 3：iOS Interruption = Auto Pause + Auto Resume
来电/闹钟/Siri → system audio session interrupt → app auto-pause → 挂断后 auto-resume（不永久打断 zero-tap loop）。

### Principle 4：Session 持久性
用户 Pause → 切 app → 接电话 → 回来 → 回到刚才的 phrase 继续。CoachState + selection 状态跨 pause/resume 保留。

---

## Repository Research

### 当前状态（按真实业务运行情况排序）

**① 音频管线 —— 完全断链**
- `priv/assets/` 是空壳 —— build 没把根目录 `assets/`（10822 mp3）复制过来
- `material_scanner.load_courses(base_path)` 返回空列表
- mount 时 fallback 到 `content.demo_lesson()`（纯文本，无 mp3 audio 字段）
- `coach_controller.speak()` 只 emit `[StartTts]`，永远不 emit `[PlayAudio]`
- Elixir shell 的 `:play_audio` case 是死代码

**② auto-play loop —— 骨架存在，未真机验证**
- Teacher TTS 结束 → `{:speech, :done}` → `handle_listen` → `MobSpeech.listen`（iOS STT）
- 但 guard_state 多层保护 + demo_lesson fallback + iOS 权限待验证

**③ CoachPlan.retry —— "幽灵字段"**
- `conversation.next_turn()` 里正确生成 `plan.retry: RetryDecision`
- `coach_controller.submit()` 里**完全不消费它** —— CoachState 没有 retry 字段
- Retry 场景和 advance 场景 Teacher 说完全一样的话
- Prompt builder 也没消费它（B1 待修复）

**④ Teacher intro prompt builder —— 在 shell 里（错误归属）**
- desktop shell: `voice.speak(phrase <> ". Please repeat.")` hardcoded
- mobile shell: `Mob.Speech.speak(sock, phrase, ...)` 只传 phrase（连 hardcoded 都没有）
- 正确归属应该在 domain `coach_ui.gleam`

**⑤ Transaction A 选课 —— 完全缺失**

**⑥ Domain 层 —— 已超越 desktop-final，不动（除了加几个字段和函数）**

### Desktop 业务逻辑参考（不是代码参考）

desktop-final tag 定义的**正确业务行为**（见 audit 报告 Part 1）：
- 每个有 mp3 的 phrase → Coach emit `[PlayAudio, StartTts]` → shell 执行 PlayAudio → 原声 → 执行 StartTts → Teacher intro
- Teacher intro prompt = `phrase <> ". Please repeat."`（当前 hardcoded，应该下沉到 domain）
- Teacher TTS 结束 → 自动开 STT → VAD silence → transcript → submit → score → feedback TTS → AutoAdvance → 下一课 → 零 tap
- CoachPlan.retry 在 conversation.next_turn 里正确生成，但 coach_controller.submit() 里被忽略（desktop 也有这个问题）

### 需要复刻的是逻辑，不是代码

**复刻**指：让 mobile 的业务行为和 desktop-final 一致。
**不照搬**指：不移植 desktop 的 shell 代码组织（plushie Actor / AsyncEvent / voice.gleam / Model opaque type）。
mobile 用自己的架构（GenServer + Mob.Screen + iOS 原生 API）实现相同的业务行为。

### 不做的事（明确排除）

| 不做 | 原因 |
|------|------|
| 回退 domain 到 desktop-final | 当前 mob domain 是更好的设计 |
| 照搬 desktop Model opaque type + 13 个 getter | Mob/Elixir 有自己的 state 管理（GenServer assigns） |
| desktop 三个 guard flags | GenServer + iOS native APIs 可以 cancel 一切 |
| desktop voice.gleam 1431 行 | 纯 platform 代码（os:cmd），mob 用 Mob framework |
| desktop plushie Actor / AsyncEvent 架构 | Mob 用回调驱动 |
| Transaction B 内部逻辑改动 | 真机音频管线通了之后再验证 |

---

## Files and Modules

### Phase -1 — 前置修复（Build pipeline + 真机验证）

| 文件 | 操作 | 变更 |
|------|------|------|
| `platforms/coach_spike/mob.exs` | **修改（R1）** | 加 build step 把根目录 `assets/` 复制到 build 产物的 `priv/assets/`。**具体做法查 Mob 文档**。 |
| `platforms/coach_spike/mix.exs` | **可能修改（R1）** | 查 Mob 文档确定正确配置位置 |
| 真机 | **测试（R2）** | 删除 app → 重新 deploy → 点 Start → 验证 mp3 原声是否播放 + iOS 权限弹窗是否出现 + MobSpeech.listen callbacks 是否到达 |
| `platforms/coach_spike/lib/speak_engl/coach_screen_live.ex` | **可能修改（R3）** | guard_state 逻辑修复 —— 真机验证后发现具体断点再改 |

### Phase 0 — Domain 业务逻辑修复（B1 + B2）

| 文件 | 操作 | 变更 |
|------|------|------|
| **`src/speak_engl/conversation.gleam`** | **可能不改** | CoachPlan.retry 当前是 `Bool`，Phase 0 可能改成 `RetryDecision`（如果 current mob 已经是 enum 就不改） |
| **`src/speak_engl/coach_controller.gleam`** | **修改（B2）** | ① CoachState 加 `retry_decision: conversation.RetryDecision` 字段。② submit() 里 case `plan.retry` 赋值它。③ 当前 mob 版本里 submit 已经 emit AutoAdvance（比 desktop 好），保持。 |
| **`src/speak_engl/coach_ui.gleam`** | **修改（B1）** | 加 `build_intro_prompt(phrase: String, retry: conversation.RetryDecision) -> String`。纯 String 拼接。和现有 `build_feedback_tts` 同级、同模式。**prompt builder 归属正确——domain 生成内容，shell 只负责 TTS 调用**。 |
| **`platforms/coach_spike/src/speak_engl/coach_screen.gleam`** | **修改（B1 + B2）** | 加 adapter wrapper：`intro_prompt(state: CoachState) -> String`，内部调 `coach_ui.build_intro_prompt(state.phrase_text, state.retry_decision)` |
| **`platforms/coach_spike/lib/speak_engl/coach_screen_live.ex`** | **修改（B1）** | `translate_side_effects` 里 `:start_tts` case：把 `Mob.Speech.speak(sock, sock.assigns.phrase, ...)` 改成 `prompt = @gleam.intro_prompt(sock.assigns.coach_state); Mob.Speech.speak(sock, prompt, ...)` |

### Phase 1 — Content Adapter + Book Progress 集成（G1-G6）

> **Scope：基础架构层只提供 Gleam adapter 和正确的 Elixir 调用链。Picker UI 由上层 App 自己写。**
>
> **上层 App 的自由度：**
> - 如何把 Course/Book/Lesson 映射到 UI 组件（书架？列表？卡片？）
> - 是否在 Course 内部分 Book（用 Lesson.id 前缀分组）
> - 是否需要跳课入口（当前医学英语不常见，但新概念可能需要）
> - 主线进度显示在哪一层

| 文件 | 操作 | 变更 |
|------|------|------|
| `platforms/coach_spike/src/speak_engl/course_selection.gleam` | **新增（G1）** | Pure Gleam helper（重命名自 scenario_selection）：`list_courses` / `lessons_in_course` / `lesson_at_index` / `next_main_line_index` / `is_last_lesson` |
| `platforms/coach_spike/src/speak_engl/scenario_store.gleam` | **重命名（G1b）** | → `book_progress_store.gleam`（已在 Phase J Step Jc 定义） |
| `platforms/coach_spike/test/course_selection_test.gleam` | **新增（G1）** | GDLTDD 测试 |
| `platforms/coach_spike/src/speak_engl/coach_screen.gleam` | **修改（G1）** | 加 adapter 入口（和 Phase J 配合）：`available_courses_with_progress` / `main_line_next_lesson` / `jump_to_lesson` / `start_main_line_session(lesson, origin=MainLine)` / `start_jump_session(lesson, origin=Jumped)` / `advance_progress_if_main_line` |
| `platforms/coach_spike/lib/speak_engl/coach_screen_live.ex` | **修改（最小范围）** | mount 时正确调用 Gleam adapter 初始化状态；session complete 时正确推进 BookProgress；drill_running guard；pause_drill 保留状态。**不写 picker UI 代码** —— 上层 App 用 Gleam adapter 自己渲染 |

### 不改

- `src/speak_engl/conversation.gleam`（current mob 已经把 retry 改成 RetryDecision enum）
- `src/speak_engl/content.gleam` — 不动
- `src/speak_engl/scoring.gleam` — 不动
- `src/speak_engl/material_loader.gleam` — 不动
- `src/speak_engl/transcript_parser.gleam` — 不动
- `src/speak_engl/ui_command.gleam` — 不动
- `src/speak_engl/etf_codec.gleam` — 不动
- `src/speak_engl/language.gleam` — 不动
- `platforms/coach_spike/src/speak_engl/material_scanner.gleam` — load_courses 已正确
- `platforms/coach_spike/src/speak_engl/mob_bridge.gleam` — 不动

---

## Implementation Steps

严格依赖顺序：**Phase -1 → 真机验证通过 → Phase 0 → 真机验证通过 → Phase 1**

### Phase -1：前置修复

#### Step R1 — Build pipeline：assets → priv/assets 复制

**方法：查 Mob framework 文档，找到配置 build 时自动复制 repo 根目录 assets 到 priv 的方式。**

Mob framework 的 Elixir mix 项目，priv 目录的处理通常有：
- `project(:app)` 里的 `priv: "path"` 选项（但这是整个 priv 路径，不是子目录复制）
- Mob 特有的 build hook（查 `mix mob.build` 是否有 before/after hooks）
- 手动在 `mix.exs` 里加 compiler hook
- 最后手段：shell script 手动复制

**GDLTDD：先写测试 → 再写实现**
- 写一个 Mix task 或 shell script 检查 `priv/assets/split/CAR0001/manifest.etf` 是否存在
- build process 执行这个检查，失败则 fail fast

**验证：**
```bash
cd platforms/coach_spike && mix compile
ls priv/assets/split/CAR0001/manifest.etf
# 应该存在
ls priv/assets/split/CAR0001/*.mp3 | wc -l
# 应该有 42 个
```

#### Step R2 — 真机验证权限 + STT callbacks

**先加 debug 日志到 `coach_screen_live.ex`：**

```elixir
def handle_info({:speech, kind, detail}, socket) do
  IO.inspect({:speech, kind, detail, status: socket.assigns.status, coach_mode: socket.assigns.coach_state}, label: "[DEBUG] speech event")
  # ... 原有逻辑
end

def handle_info(:stt_started, socket) do
  IO.inspect({:stt_started, status: socket.assigns.status}, label: "[DEBUG] stt")
  # ...
end

def handle_info({:stt_result, text}, socket) do
  IO.inspect({:stt_result, text}, label: "[DEBUG] stt final")
  # ...
end

def mount(_p, _s, socket) do
  IO.inspect(MobSpeech.permissions(), label: "[DEBUG] permissions")
  # ...
end
```

**真机步骤：**
1. 删除 CoachSpike app（清除已授予权限）
2. `mix mob.deploy --device`
3. 打开 app → 截图权限弹窗 → 点 Allow
4. 点 Start → 等 mp3 + Teacher TTS 播完
5. 对着 app 说一段 → 停说 → 等 5 秒
6. 看 Xcode console 的 debug 输出

**关键验证点：**
- mp3 clip 是否播放？（应该能听到教材原声）
- `{:speech, :done, :phrase}` 是否到达？
- `{:stt_started}` 是否到达？status 是什么值？
- `{:stt_result, text}` 是否到达？text 是什么？
- 如果没到达，iOS 到底发了什么 callback？

#### Step R3 — guard_state 修复（仅在 R2 发现断点后做）

**不要预写修复代码。** R2 真机测试后，根据 debug 输出定位具体断点：
- `guard_state(socket, :recording, [:recording])` → 可能需要放宽到 `[:speaking, :listening, :recording]`
- `finish_attempt` 里的 guard 可能过于严格
- STT 开启时机可能不对

---

### Phase 0：Domain 业务逻辑修复（B1 Prompt Builder + B2 Retry 消费）

**前提：Phase -1 完成，真机确认 mp3 + STT 管线跑通。**

#### Step 0a — Gleam Domain `coach_controller.gleam`：CoachState 加 retry_decision 字段

**GDLTDD 流程：**
1. **读当前文件**，看 CoachState 完整定义
2. **更新模块 `////` 文档**：加一句说明 retry_decision 字段
3. **改 CoachState 类型定义**（在 conversation.RetryDecision 里加字段）
4. **改 coach_controller.start()**：初始化 retry_decision = Advance（开始是第一次，不是 retry）
5. **改 coach_controller.submit()**：case `plan.retry` 赋值给 CoachState.retry_decision
6. **shape test** — 锁定 API 签名（`gleam build --warnings-as-errors`）
7. **behaviour test** — retry 场景 CoachState.retry_decision = Retry，advance 场景 = Advance
8. **gleam test + gleam format --check**

#### Step 0b — Gleam Domain `coach_ui.gleam`：build_intro_prompt

**GDLTDD 流程：**
1. **读当前文件**，看模块文档 + 现有 build_feedback_tts
2. **更新模块 `////` 文档**：加一句说明新增 prompt builder
3. **写 `///` 函数 doc：**
   ```gleam
   /// Build the teacher's spoken intro for TTS:
   ///   Advance → "phrase. Please repeat."
   ///   Retry   → "phrase. Try again. Please repeat."
   /// Pure string concat. No platform deps. Shell should call this, never build
   /// the prompt itself — that would re-hardcode the shell logic.
   pub fn build_intro_prompt(phrase: String, retry: conversation.RetryDecision) -> String {
     todo as "..."
   }
   ```
4. **shape test** — 锁定 API 签名
5. **behaviour test** — Advance 场景、Retry 场景、空 phrase case
6. **填 body** → `gleam build --warnings-as-errors && gleam test && gleam format --check`

**预期输出：**
```gleam
case retry {
  Retry -> phrase <> ". Try again. Please repeat."
  Advance -> phrase <> ". Please repeat."
}
```

#### Step 0c — Gleam Adapter `coach_screen.gleam`：intro_prompt wrapper

```gleam
/// Wrapper so the Elixir shell never imports coach_ui or conversation directly.
pub fn intro_prompt(state: coach_controller.CoachState) -> String {
  coach_ui.build_intro_prompt(state.phrase_text, state.retry_decision)
}
```

GDLTDD：doc → skeleton → compile → test → body

#### Step 0d — Elixir shell 修改

在 `translate_side_effects` 里找到 `:start_tts` case：
```elixir
# Before
:start_tts, sock ->
  Mob.Speech.speak(sock, sock.assigns.phrase, voice: sock.assigns.language)

# After
:start_tts, sock ->
  prompt = @gleam.intro_prompt(sock.assigns.coach_state)
  Mob.Speech.speak(sock, prompt, voice: sock.assigns.language)
```

**真机验证：**
- 正常场景：Teacher 说 "I came to the emergency department. Please repeat."
- retry 场景（需要先跑一个 low accuracy 的 attempt）：Teacher 说 "... Try again. Please repeat."

---

### Phase P：Pause/Resume + iOS Interruption（B3 + B4 + B5）

**前提：Phase -1 + Phase 0 完成，真机确认音频管线 + prompt + retry 都跑通。**

**为什么在 Transaction A 之前做：** picker ↔ drill 切换、pick_course 的 drill_running guard、back_to_picker 都需要 Pause 语义正确才能实现。

**核心变化：** 把当前的 `pause_all`（reset 语义）改成两个函数：`pause_drill`（保留状态）+ `resume_drill`（从当前 phrase 继续）。

#### Step Pa — pause_drill（保留状态，只 cancel platform IO）

```elixir
# 当前 pause_all (reset 语义 — 全丢):
defp pause_all(socket) do
  {state, _} = @gleam.handle_stop(socket.assigns.coach_state)  # ← reset
  MobSpeech.stop(socket)
  Mob.Speech.stop_speaking(socket)
  Mob.Audio.stop_playback(socket)
  cancel_timer(socket, :tts_timer)
  cancel_timer(socket, :stt_timer)
  assign(socket, :pending_auto_advance, false)
  assign(socket, :tts_context, nil)
  assign(socket, :status, :ready)  # ← reset
end

# 正确 pause_drill (保留状态):
defp pause_drill(socket) do
  # 1. Cancel platform IO — 立即生效
  socket = MobSpeech.stop(socket)
  socket = Mob.Speech.stop_speaking(socket)
  socket = Mob.Audio.stop_playback(socket)

  # 2. Cancel pending timers
  socket = cancel_timer(socket, :tts_timer)
  socket = cancel_timer(socket, :stt_timer)

  # 3. 清除 pending flags — 防止 stale callback 推进状态
  socket = Mob.Socket.assign(socket, :pending_auto_advance, false)
  socket = Mob.Socket.assign(socket, :tts_context, nil)

  # 4. 保留所有 domain + selection 状态，只改 status
  #    保留: coach_state (含 session.index, phrase_text, retry_decision, turn history)
  #    保留: selected_course_id, selected_lesson_id
  #    保留: mode (:drill)
  Mob.Socket.assign(socket, :status, :paused)
end
```

**handle_info 改造：**
```elixir
# Before:
def handle_info({:tap, :pause}, socket), do: {:noreply, pause_all(socket)}

# After:
def handle_info({:tap, :pause}, socket), do: {:noreply, pause_drill(socket)}
def handle_info({:tap, :resume}, socket), do: {:noreply, resume_drill(socket)}
```

#### Step Pb — resume_drill（从当前 phrase 继续）

```elixir
defp resume_drill(socket) do
  case socket.assigns.coach_state.complete do
    true ->
      # Lesson 已完成 — 不应该被 pause，正常不该走到这里
      assign(socket, :status, :complete)
    false ->
      # 从 coach_controller.speak() 拿当前 phrase → 回到子流程①
      {state, commands} = @gleam.handle_speak(socket.assigns.coach_state)
      socket = @gleam.apply_state(socket, state)
      socket = translate_side_effects(commands, socket)
      assign(socket, :status, :speaking)
  end
end
```

**关键：`coach_state.session.index` 在 pause 期间完全不变**，所以 resume 时 `handle_speak` 拿的还是同一个 phrase。

#### Step Pc — iOS Interruption（B4）

**方法：查 Mob framework 如何订阅 `AVAudioSession.interruptionNotification`。**

两种可能路径：
1. Mob framework 已经有 `handle_info` hook 机制 —— 加 interruption 事件 handle_info
2. 需要写原生 iOS plugin 监听通知 → 通过 Mob bridge 发 Elixir 事件

**正确行为：**
```elixir
# iOS audio session interrupted (来电/闹钟/Siri):
def handle_info({:ios_audio_interrupt, :began}, socket) do
  # User 在 drill 中 → auto-pause
  if drill_active?(socket), do: {:noreply, pause_drill(socket)}
  else, do: {:noreply, socket}
end

# iOS audio session interruption ended, shouldResume = true:
def handle_info({:ios_audio_interrupt, :ended, should_resume: true}, socket) do
  if socket.assigns.status == :paused, do: {:noreply, resume_drill(socket)}
  else, do: {:noreply, socket}
end
```

**Mob framework 有 interruption 订阅机制？** → R1 之后 Phase P 之前需要查 Mob 文档确认。

#### Step Pd — CoachStatus 加 Paused variant（可能需要）

当前 domain `coach_ui.gleam` 的 CoachStatus：`Ready, Speaking, Listening, Recording, Scoring, Feedback, Complete`。

**`Paused` 应该不应该在 domain？**
- Pause 是 shell 行为（platform IO 取消），不是 domain 状态
- Coach 在 pause 期间完全不知道 shell 在 paused —— domain session.index 不变
- **但 shell 内部需要 `:paused` 状态**（Elixir atoms 不需要 Gleam domain 定义）
- 结论：**不改 domain CoachStatus**，shell 自己用 Elixir atom `:paused`

---

### Phase J：Line 2 Session Journal（J1-J6）

**前提：Phase -1 + Phase 0 + Phase P 完成，真机确认音频管线 + prompt + retry + pause/resume 都跑通。**

**为什么在 Phase P 之后：**
1. Phase P 之后 pause_drill 不再 reset CoachState —— Session.turns 数据在 pause 时完整保留，可以持久化
2. pause_drill() 最后调 save_session() —— crash 后也能恢复，mount 时可以从持久化恢复
3. 持久化依赖 etf_codec（已存在）和 iOS Documents 目录（Mob framework 应该支持）

#### Step Ja — Domain: Session 加 created_at + id + origin（J1 + J2）

**Conversation.gleam 改动：**
```gleam
/// Session 来源 —— 主线正常推进 vs 用户手动跳跃
pub type SessionOrigin {
  MainLine    // 主线正常训练 —— 推进 BookProgress
  Jumped      // 跳跃 session —— 不推进 BookProgress，不参与复习
}

pub type Session {
  Session(
    id: String,                          // NEW: unique session ID
    lesson: content.Lesson,
    origin: SessionOrigin,               // NEW: MainLine vs Jumped
    index: Int,
    turns: List(Turn),
    status: SessionStatus,
    retried_at: option.Option(Int),
    created_at: Int,                     // NEW: Unix ms timestamp
  )
}

pub type Turn {
  Turn(
    phrase: content.Phrase,
    attempt: String,
    score: scoring.Score,
    created_at: Int,                     // NEW: Unix ms timestamp
  )
}
```

**start_session() 改签名（加 origin 参数）：**
```gleam
pub fn start_session(lesson: content.Lesson, origin: SessionOrigin) -> Session {
  Session(
    id: lesson.id <> "-" <> generate_uuid(),
    lesson:,
    origin:,                              // NEW
    index: 0,
    turns: [],
    status: InProgress,
    retried_at: option.None,
    created_at: get_time_ms(),            // NEW
  )
}
```

**next_turn() 填充 Turn.created_at：**
```gleam
let turn = Turn(
  phrase:,
  attempt:,
  score:,
  created_at: get_time_ms(),              // NEW
)
```

**CoachController.start() 改调用：**
```gleam
// 当前: coach_controller.start(lesson)
// 改成: coach_controller.start(lesson, origin)
// CoachState 构造时带 session.origin
```

**GDLTDD 流程：** doc → skeleton → compile（改所有 callers）→ test → body

#### Step Jb — Gleam: session_store.gleam（J3）

新建 `platforms/coach_spike/src/speak_engl/session_store.gleam`：

```gleam
//// Session persistence API.
////
//// OWNS: serialize / deserialize / save / load / list / delete
//// READS: speak_engl.conversation.{type Session, type Turn}
//// USES: speak_engl.etf_codec.encode/decode
//// MUST NOT: import platform modules, have @external (除了 etf_codec)
////            不知道 iOS vs Android —— shell 传 absolute dir path

import gleam/io
import gleam/list
import gleam/option.{type Option}
import gleam/string
import speak_engl.etf_codec
import speak_engl.conversation.{type Session}

/// File name convention: `session-<id>.etf`
/// Shell provides absolute path to iOS Documents directory.
pub fn save(session: Session, dir: String) -> Nil {
  let bytes = etf_codec.encode(session)
  let path = dir <> "/session-" <> session.id <> ".etf"
  io.write_file(path, bytes)
}

/// Load a specific session by id.
pub fn load(session_id: String, dir: String) -> Option(Session) {
  let path = dir <> "/session-" <> session_id <> ".etf"
  case io.file_exists(path) {
    True -> option.Some(etf_codec.decode(io.read_file(path)))
    False -> option.None
  }
}

/// List all persisted sessions. Returns newest first.
pub fn list_all(dir: String) -> List(Session) {
  // io.list_directory + filter session-*.etf + decode + sort by created_at desc
  // ... implementation
}

/// Load the most recent session that matches a lesson id.
pub fn load_most_recent_by_lesson(lesson_id: String, dir: String) -> Option(Session) {
  list_all(dir)
  |> list.filter(fn(s) { s.lesson.id == lesson_id })
  |> list.first
}

/// Delete a session file.
pub fn delete(session_id: String, dir: String) -> Nil {
  let path = dir <> "/session-" <> session_id <> ".etf"
  io.delete_file(path)
}
```

**GDLTDD：** 先写 tests（save → load roundtrip；load nonexistent → None；list_all 多个；按 lesson filter），再填 body。

#### Step Jc — Gleam: book_progress_store.gleam（J3）

**新建**（和 session_store 同级，用同样的 etf_codec + Gleam/io 模式）：

```gleam
//// BookProgress persistence — per Scenario 主线进度追踪
////
//// OWNS: save / load / update / get_main_line_lesson
//// USES: etf_codec.encode/decode, gleam/io
//// MUST NOT: import platform modules
////
//// 主线进度 = 用户正常训练时的进度
//// 跳跃进度 = 同 app 内临时的，重启丢失，不持久化

import gleam/io
import gleam/option.{type Option, None, Some}
import speak_engl.etf_codec

/// 每本书（Scenario）的主线进度
pub type BookProgress {
  BookProgress(
    scenario_id: String,         // 对应 content.Scenario.id
    main_line_index: Int,        // 主线进度 = 已完成的最后一课 index
                                 //    0 = 还没开始
                                 //    N = 完成了前 N 课
    updated_at: Int,             // 最后一次主线训练结束时间（Unix ms）
  )
}

/// 根据主线进度拿到"下一课"的 Lesson id
/// Shell 调这个来决定 start_session 用哪个 lesson
pub fn next_lesson_id(progress: BookProgress) -> Int {
  progress.main_line_index
  // 返回 index = 已完成数 —— 因为 index 从 0 开始
}

/// 主线完成了一课 → 更新进度（只在 origin == MainLine 时调用）
pub fn advance_main_line(progress: BookProgress, lessons_completed: Int) -> BookProgress {
  BookProgress(
    ..progress,
    main_line_index: progress.main_line_index + lessons_completed,
    updated_at: get_time_ms(),
  )
}

/// Save to `progress-<scenario_id>.etf`
pub fn save(progress: BookProgress, dir: String) -> Nil {
  let bytes = etf_codec.encode(progress)
  let path = dir <> "/progress-" <> progress.scenario_id <> ".etf"
  io.write_file(path, bytes)
}

/// Load by scenario id。不存在返回 default（main_line_index=0）
pub fn load(scenario_id: String, dir: String) -> BookProgress {
  let path = dir <> "/progress-" <> scenario_id <> ".etf"
  case io.file_exists(path) {
    True -> etf_codec.decode(io.read_file(path))
    False -> BookProgress(
      scenario_id:,
      main_line_index: 0,
      updated_at: 0,
    )
  }
}
```

**何时调 advance_main_line：**
- 主线 session 的 `session.status == Complete`（所有 phrase 完成）时
- **只在 session.origin == MainLine 时调** —— 跳跃 session 不推进主线
- 可能在 Phase J shell 层或 Phase 1 Transaction A 里处理

**GDLTDD：** doc → skeleton → compile → test → body

#### Step Jd — Gleam Adapter + Elixir Shell（J4-J6）

**coach_screen.gleam 加 wrapper：**
```gleam
pub fn save_session(state: coach_controller.CoachState, dir: String) -> Nil {
  session_store.save(state.session, dir)
}
pub fn load_session(session_id: String, dir: String) -> Option(coach_controller.CoachState) { ... }
pub fn list_sessions(dir: String) -> List(conversation.Session) { ... }
```

**Elixir shell pause_drill() 尾部加：**
```elixir
defp pause_drill(socket) do
  socket = MobSpeech.stop(socket)
  socket = Mob.Speech.stop_speaking(socket)
  socket = Mob.Audio.stop_playback(socket)
  socket = cancel_timer(socket, :tts_timer)
  socket = cancel_timer(socket, :stt_timer)
  socket = Mob.Socket.assign(socket, :pending_auto_advance, false)
  socket = Mob.Socket.assign(socket, :tts_context, nil)
  
  # NEW: persist session — crash-safe resume
  save_session_to_filesystem(socket)
  
  Mob.Socket.assign(socket, :status, :paused)
end

defp save_session_to_filesystem(socket) do
  dir = session_dir()  # iOS app Documents目录 — 查 Mob framework 怎么拿
  @gleam.save_session(socket.assigns.coach_state, dir)
end

defp session_dir do
  # 查 Mob.Screen 怎么拿 app persistent storage path
  # Mob.Storage.persistent_path() 或类似
end
```

**Elixir shell mount 时检查未完成 session：**
```elixir
def mount(_p, _s, socket) do
  dir = session_dir()
  case @gleam.load_most_recent_in_progress(dir) do
    {:ok, session} ->
      # 有未完成 session — 进入 picker 模式，但底部显示 banner:
      # "上次有个未完成的训练 (Lesson 01 CAR0001)，是否继续？"
      # 用户点 Continue → resume_session()
      # 用户点 Discard → new_session()
      socket = Mob.Socket.assign(socket, :pending_session, session)
      socket = Mob.Socket.assign(socket, :mode, :picker)
      # ...
    {:error, :none} ->
      # 正常 mount — picker 模式
      # ...
  end
end
```

---

### Phase 1：Content Adapter + Book Progress 集成（G1-G6）

**前提：Phase -1 + Phase 0 + Phase P + Phase J 全部完成，真机确认音频管线 + prompt + retry + pause/resume + session 持久化 + BookProgress 都跑通。**

**Scope 确认：** 基础架构层只提供 Gleam adapter + Elixir shell 正确调用链。Picker UI（书架渲染、跳课入口、进度显示）由上层 App 用 SwiftUI/Compose 自己画。

#### Step 1a — Gleam Pure Helper `course_selection.gleam`（GDLTDD）

新建 `platforms/coach_spike/src/speak_engl/scenario_selection.gleam`：

```gleam
//// 纯函数：Scenario + BookProgress → 下一课
//// 不知道 shell、不知道 Elixir、不知道 BookProgress store

import gleam/list
import gleam/option.{type Option, None, Some}
import speak_engl.content.{type Course, type Lesson, type Scenario}
import speak_engl.book_progress_store.{type BookProgress}

/// Scenario 所有 lessons 按顺序展开（从 Course 里摊平）
pub fn all_lessons(scenario: Scenario) -> List(#(Int, Lesson)) {
  // 遍历 scenario.lessons，返回 #(index, lesson) pairs
  // index 从 0 开始
}

/// 根据 BookProgress 拿主线下一课 index
/// main_line_index = 已完成数 → next = main_line_index
pub fn next_main_line_index(progress: BookProgress) -> Int {
  progress.main_line_index
}

/// 根据 index 拿 lesson（None = 已经没有更多课）
pub fn lesson_at_index(scenario: Scenario, index: Int) -> Option(Lesson) {
  all_lessons(scenario)
  |> list.drop(index)
  |> list.first
  |> option.map(fn(#(_, lesson)) { lesson })
}

/// 是否是最后一课（用来决定 complete 行为）
pub fn is_last_lesson(scenario: Scenario, index: Int) -> Bool {
  let total = all_lessons(scenario) |> list.length
  index >= total - 1
}
```

**GDLTDD：** doc → skeleton → compile → test → body

#### Step 1b — Gleam Adapter `coach_screen.gleam` 扩展

adapter 入口（Elixir shell 永远不直接 import content 或 book_progress_store）：

```gleam
// Scenario 列表 + BookProgress per scenario
pub fn available_scenarios_with_progress(
  base_path: String,
  progress_dir: String,
) -> List(#(Scenario, BookProgress))

// 拿主线下一课（根据 BookProgress）
pub fn main_line_next_lesson(
  scenario: Scenario,
  progress: BookProgress,
) -> Option(Lesson)

// 拿第 n 课（跳跃入口）
pub fn jump_to_lesson(
  scenario: Scenario,
  lesson_index: Int,
) -> Option(Lesson)

// 启动主线 session（origin = MainLine）
pub fn start_main_line_session(
  lesson: Lesson,
) -> #(CoachState, List(UiCommand))

// 启动跳跃 session（origin = Jumped）
pub fn start_jump_session(
  lesson: Lesson,
) -> #(CoachState, List(UiCommand))

// 主线完成后更新 BookProgress（advance by 1 lesson）
pub fn advance_progress_if_main_line(
  session: conversation.Session,
  progress: BookProgress,
  dir: String,
) -> Nil
// 内部: if session.origin == MainLine then advance_main_line + save
```

#### Step 1c — Elixir Shell：Scenario Picker + 双轨处理

**改 `coach_screen_live.ex`：**

**① mount 流程 —— 书架（Scenario picker）替代直接进 drill：**
```elixir
def mount(_p, _s, socket) do
  dir = session_dir()
  scenarios_progress = @gleam.available_scenarios_with_progress("assets", dir)
  socket = Mob.Socket.assign(socket, :scenarios_progress, scenarios_progress)
  socket = Mob.Socket.assign(socket, :mode, :bookshelf)  # :bookshelf ↔ :drill
  socket = Mob.Socket.assign(socket, :selected_scenario_id, nil)
  socket = Mob.Socket.assign(socket, :session_origin, nil)  # :main_line | :jumped
  # 不初始化 coach_state —— start_main_line_session / start_jump_session 时才初始化
  {:ok, socket}
end
```

**② 用户点 Scenario → 进主线（自动从 BookProgress 下一课开始）：**
```elixir
def handle_info({:tap, {:pick_scenario, scenario_id}}, socket) do
  case Enum.find(socket.assigns.scenarios_progress, &match?({%{id: ^scenario_id}, _}, &1)) do
    {scenario, progress} ->
      case @gleam.main_line_next_lesson(scenario, progress) do
        {:ok, lesson} ->
          {state, cmds} = @gleam.start_main_line_session(lesson)
          socket = @gleam.apply_state(socket, state)
          socket = translate_side_effects(cmds, socket)
          socket = assign(socket, :mode, :drill)
          socket = assign(socket, :selected_scenario_id, scenario_id)
          socket = assign(socket, :session_origin, :main_line)
          {:noreply, socket}
        {:error, :none} ->
          # 这个 Scenario 所有课都完成了 —— 提示用户
          {:noreply, put_flash(socket, :info, "这本书已经学完了！")}
      end
    nil -> {:noreply, socket}
  end
end
```

**③ 用户跳课（手动选某一课，可能急需）：**
```elixir
def handle_info({:tap, {:jump_to_lesson, lesson_index}}, socket) do
  # drill_running guard
  if drill_active?(socket) do
    {:noreply, put_flash(socket, :error, "训练进行中，先 pause 再跳课")}
  else
    # 跳跃 session —— origin = Jumped
    {state, cmds} = @gleam.start_jump_session(lesson)
    socket = @gleam.apply_state(socket, state)
    socket = translate_side_effects(cmds, socket)
    socket = assign(socket, :session_origin, :jumped)  # 关键标记
    {:noreply, socket}
  end
end
```

**④ drill complete → 只在 origin=MainLine 时推进 BookProgress：**
```elixir
# 当前 coach_state.complete == true 时的 handle_info
# 加一步:
def handle_info(:lesson_completed, socket) do
  # ... 现有 complete 处理 ...

  # 只在主线 session 时推进主线进度
  if socket.assigns.session_origin == :main_line do
    dir = session_dir()
    progress = load_progress_for(socket.assigns.selected_scenario_id, dir)
    @gleam.advance_progress_if_main_line(
      socket.assigns.coach_state.session, progress, dir
    )
    # 刷新 scenarios_progress assign（让 UI 显示更新后的进度）
    socket = refresh_scenarios_progress(socket)
  end

  {:noreply, socket}
end
```

**⑤ back_to_picker / exit_lesson（暂停 drill + 不影响 BookProgress）：**
```elixir
def handle_info({:tap, :back_to_picker}, socket) do
  # 先 pause drill（如果在运行中）
  socket = if drill_active?(socket), do: pause_drill(socket), else: socket
  # 切回 bookshelf 模式
  socket = Mob.Socket.assign(socket, :mode, :bookshelf)
  {:noreply, socket}
end

def handle_info({:tap, :exit_lesson}, socket) do
  # pause + 清所有 drill 状态 + 切回 bookshelf
  socket = pause_drill(socket)
  socket = Mob.Socket.assign(socket, :mode, :bookshelf)
  socket = Mob.Socket.assign(socket, :session_origin, nil)
  socket = Mob.Socket.assign(socket, :status, :ready)
  {:noreply, socket}
end
```

**⑥ drill_running guard 函数（picker 操作 block drill 期间）：**
```elixir
defp drill_active?(socket) do
  socket.assigns.status in [:speaking, :listening, :recording, :scoring, :feedback, :paused]
  # 注意 :paused 也 block —— pause 时也不能换书
end
```

**⑦ render 分支（render_bookshelf / render_drill）：**
- **bookshelf 模式**：展示所有 Scenario（像听书软件书架）+ 每个 Scenario 的主线进度（"已完成 3/270 课"）+ 点 Scenario 自动进主线下一课 + 长按/右键显示"跳课"入口
- **drill 模式**：现有 drill UI（基本不变）

---

## Dependencies and Considerations

### Phase 严格依赖顺序

```
Phase -1 (R1 assets build + R2 真机 STT 验证 + R3 guard_state if needed)
  ↓ 真机确认 mp3 + STT 跑通
Phase 0 (B1 prompt builder + B2 retry 消费)
  ↓ 真机确认 Teacher 说完整 prompt + retry 场景正确
Phase P (B3 Pause/Resume + B4 iOS interruption)
  ↓ 真机确认 Pause 保留状态、Resume 从当前 phrase 继续
Phase J (J1 Session 时间戳/ID + J2 Session.origin + J3 BookProgress store + J4 session_store.gleam + J5 shell 持久化)
  ↓ 真机确认 pause 后 crash 再打开 → 自动恢复；BookProgress 跨 session 持久化
Phase 1 (G1-G6 Scenario picker + 主线/跳跃双轨)
  ↓ 真机完整验证
```

**为什么 Phase 顺序不能换：**
- Phase 0 改 Teacher TTS prompt → 但如果 Phase -1 没修好，demo_lesson fallback 里 Teacher 说什么用户体验都断的
- Phase P 改 Pause 语义 → 但如果 Session 在 pause 时会被 reset，Phase J 持久化就是保存了一个空 session
- Phase J 依赖 Phase P 的 pause_drill 保留 Session 数据
- Phase 1 加选课 → 但如果音频管线没跑通，用户选了课也只有 TTS 没有 mp3

### Mob framework 文档依赖

- **R1 (assets build)**: 必须查 Mob 文档
- **iOS build pipeline**: `mix mob.deploy --device` 或等价命令
- **Mob.Screen GenServer assigns**: 当前代码已经在用 `Mob.Socket.assign/2`，模式成熟

### Gleam → Elixir interop

- Gleam 编译到 BEAM .beam，Elixir `:` 直接 import
- Gleam `Option(Course)` 在 BEAM = `{ok, #course{...}}` 或 `none`
- Gleam `#(String, Lesson)` 在 BEAM = `{"CAR0001", #lesson{...}}`
- Gleam `RetryDecision.Retry` = `:retry`（BEAM atom）
- Gleam `RetryDecision.Advance` = `:advance`（BEAM atom）
- Elixir 侧 `case @gleam.build_intro_prompt(...) do: ...`

### CoachState.retry_decision 在 Elixir 侧的传递

CoachState 是 Gleam opaque type，Elixir 侧不应该直接读取字段值——**应该全通过 Gleam adapter wrapper**。即 intro_prompt wrapper 内部调 build_intro_prompt(Elixir 传入的 phrase_text, retry_decision)。

### Transaction B 的 auto play loop 保持不变

所有 Transaction B 的 handle_info / translate_side_effects / pause_all / finish_attempt / render_coaching 在 Phase 1c **不动**。改动集中在：
- mount 默认模式改了（picker 而不是 drill）
- 加了 drill_running guard（Transaction A 入口的保护）
- lesson complete 后可能 auto-advance 到下一课（G4）

---

## Validation

每个 Phase 完成后：

```bash
# Gleam 编译 + 测试 + format
cd platforms/coach_spike && gleam build --warnings-as-errors && gleam test && gleam format --check

# 主包 domain 也确认
cd /Users/jk/gits/hub/prog_langs/swift/two_way_com_training/speak_engl && gleam build --warnings-as-errors && gleam test
```

最终真机完整验证（iOS）：

**Scenario Picker + 主线/跳跃双轨（Principle 5 + 6）：**
```
□ App 启动 → 显示书架（Scenario 列表，像听书软件） ← G1
□ 每个 Scenario 显示主线进度（如 "已完成 3/270 课"） ← G1b
□ 第一次打开某 Scenario → BookProgress default 0 → 从第 0 课开始 ← J3
□ 点 Scenario → 自动从主线进度下一课开始训练 ← Principle 5
□ 某课 complete → BookProgress.advance_main_line(+1) → 下一课 ← G4
□ 训练 3 课 → Pause → kill app → 重开 → 同一 Scenario 自动从第 4 课开始 ← J3+J5
□ 跳到第 35 课（跳跃入口）→ session.origin = Jumped ← G5
□ 跳跃 session 内 complete → BookProgress 不变（还是主线第 7 课）← Principle 6
□ 跳跃 session 内 complete → 同 app 生命周期内可以继续第 36 课 ← Principle 6
□ 跳跃 session 后 kill app → 重开 → 回到主线第 8 课（不是 36） ← Principle 6
□ drill 运行中尝试跳课 → 被 guard block ← G2
```

**Line 2 持久化（Phase J）：**
```
□ Pause → session_store.save() → ETF 文件写入 Documents ← J4
□ Kill app → 重开 → 检测到 InProgress session → 提示 "上次有未完成训练，是否继续？" ← J5
□ Resume → CoachState.session.index 正确恢复（同 phrase）
□ BookProgress 文件存在 → load 返回正确 main_line_index ← J3
□ Session.origin = MainLine → advance_main_line 生效
□ Session.origin = Jumped → advance_main_line 被跳过
□ Turn.created_at 每次 submit 后 > 0 ← J1
□ 时间估算：根据 Session.created_at + 历史 average 推算训练时长 ← Principle 7
```

**子流程 ①-④ 全闭环：**
```
□ 点 Start → 听到 mp3 原声                   ← 子流程① R1
□ mp3 播完 → Teacher 说完整句                 ← 子流程① + B1
□   正常: "Please repeat."
□   retry: "Try again. Please repeat."
□ Teacher TTS 完 → mic 自动开                ← 子流程②
□ 用户说话 → 停说 → 自动 finalize → 评分      ← 子流程② + ③
□ Teacher 说反馈 → 自动进下一课               ← 子流程③
□ 连续 N 课零 tap（整本书连续训练）            ← Principle 1 验证
□ 故意说低分（accuracy < 0.8）→ Teacher retry prompt ← B2
```

**Pause/Resume（Principle 2）：**
```
□ 训练中途点 Pause → mp3/TTS/STT 立即停 → 状态翻 paused ← B3
□ 点 Resume → 从当前 phrase 继续 ← B3
□ Resume 后 CoachState.session.index 不变（不从头开始）
□ Pause 后 BookProgress 不推进（session 没 complete）
```

**iOS Interruption（Principle 3）：**
```
□ Drill 中来电 → auto-pause ← B4
□ 挂掉电话 → auto-resume（从 interrupted 的 phrase 继续）← B4
□ Drill 中闹钟响 → 同上
□ Drill 中 Siri → 同上
```

---

## Risks and Handling

### Risk 1: Mob framework 没有自动复制 repo 根目录 assets 的标准配置

**Handling:**
- 先查 Mob 文档 + 搜索 mob repository 的 examples
- 如果没有标准配置，写自定义 Mix compiler task
- 手动方案：在 mix.exs project 配置里加 `priv: "assets"`
- 最后手段：shell script `cp -r assets/* platforms/coach_spike/priv/assets/`

### Risk 2: guard_state 问题在 R2 真机验证后才暴露

**Handling:**
- 不要预写修复代码
- R2 先加 debug 日志，跑一遍看真实值
- 根据断点具体位置写修复

### Risk 3: Elixir 侧 Gleam 返回值解包错类型

**Handling:**
- Gleam 端每个 Phase 写 behaviour test 锁定返回值 shape
- Elixir 端用 `case` 覆盖所有分支（`{ok, _}` / `:none`）
- 真机测试先验证 Gleam interop 正确

### Risk 4: gleam build --warnings-as-errors 失败

**Handling:** 每个 Gleam 文件写完立即编译检查

### Risk 5: 真机 iOS 权限弹窗被 dismiss

**Handling:**
- R2 测试时显式删除 app 重新安装
- 测试步骤里截图弹窗 + 记录是否 Allow
- 如果测试后还 Deny，让用户去 Settings → Privacy & Security 手动 Allow

### Risk 6: CoachState 加 retry_decision 字段后影响现有测试

**Handling:**
- `gleam build --warnings-as-errors` 会立刻报哪些地方没提供新字段
- 现有的 `test/speak_engl/coach_controller_test.gleam` 里 CoachState 构造需要补新字段
- 这是改 domain 的正常连锁反应，GDLTDD 流程里 shape test 会覆盖

### Risk 7: iOS interruption notification 在 Mob framework 里怎么订阅？

**Handling:**
- **Phase P 开始前必须查 Mob 文档** —— 看 Mob 是否有原生机制订阅 `AVAudioSession.interruptionNotification`
- 如果 Mob 没有 → 可能需要写小型原生 iOS plugin（Mob 的 plugin 机制支持 Zig native bridge）
- 备选：Info.plist 的 `UIBackgroundModes: audio` + `AVAudioSession` delegate 可能需要手动在 native 层处理

### Risk 8: Pause 在不同 phase 的 edge cases

**edge cases：**
- Pause 在 mp3 播放中途 → resume 时 mp3 从头开始还是从中间续？（当前设计是从头开始——Coach emit speak() 会重新 emit PlayAudio + StartTts）
- Pause 在 STT listening 中途 → resume 时重新开 STT（正确——VAD 已经失效）
- Resume 时 mp3/TTS/STT 可能需要重新初始化 session → Mob.Audio 是否有 resume 语义？
- 如果 Mob.Audio.stop_playback 后需要重新 play（而不是 resume），这是 OK 的——从头放原声更清晰

**Handling:** Phase P Step Pa 先跑真机 edge case 测试，按实际行为调整。

### Risk 9: Gleam os.get_time() 跨平台一致性（Phase J）

**Handling:**
- Gleam `gleam/os.get_time()` 在 BEAM 上返回的是 Erlang `os:system_time(millisecond)` —— Unix epoch ms，iOS/Android 都一致
- 但需要确认 Gleam 版本支持（查 current Gleam version）
- 如果 Gleam 版本太老没有 `gleam/os`，可以用 OTP `erlang:system_time(millisecond)` via `@external(erlang, "erlang", "system_time")`

### Risk 10: Gleam io 文件 API 在 iOS sandbox 里的可用性（Phase J）

**Handling:**
- `gleam/io.write_file` / `io.file_exists` / `io.read_file` 在 BEAM 上都是 OTP 文件操作
- iOS sandbox 里 app 只能写自己的 Documents/ 目录 —— 这个路径由 shell（Elixir）传，Gleam 只负责读写
- Gleam 侧不需要关心 sandbox —— 它只操作 shell 传进来的 absolute path
- 真机测试时用已知可写的路径（例如 `System.tmp_dir()` 或 `Mob.Storage.persistent_path()`）

### Risk 11: Session / Turn 加字段后影响 etf_codec 兼容性

**Handling:**
- ETF 格式是 OTP term_to_binary —— Session struct 加新字段后，旧 binary 无法 decode（因为 tag 变化）
- 但这是 Phase J 的第一个版本，没有已存在的 session 文件 —— 没有兼容问题
- **将来字段变动时**需要加版本号（Session 里加 version: Int 字段），但当前不需要
