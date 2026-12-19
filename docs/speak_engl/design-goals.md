# UI Design — Speak Engl Mobile App (2026-12-02 Owner Verbatim)

> **Source:** owner direct instructions, session 2026-12-02. Verbatim quotes
> block-quote and italic; structured restatements are my framing. No
> meaning change intended — if anything drifts, the quoted text is authority.

---

## 总体设计原则

### 场景驱动 — 用户是分心的

> *"用户训练英语听说的时候，可能手里还在炒菜或者洗碗，没有那么多手去按你的 app，再说他是练习口耳，不是练手的。"*

> *"除非他想要停下（然后想要重新开始），他需要用手，否则我们都给他自动排好了，他只需要用耳朵和嘴巴，听和说。"*

这两条合在一起就是**整个交互设计的核心公式**：

```
Start  ──► TTS (自动) ──► STT 自动监听 ──► 停止录音 ──► scoring ──► feedback ──► 自动下一轮
 │                                                                                        │
 └────────────────────────── 用户只按这一次 ───────────────────────────────────────────────┘
                              （之后全程听 + 说，不动手）

Pause ──► 任何时刻紧急暂停（电话响了，铲子翻了，水洒了）
Resume ──► 从中断点继续
```

**因此：**

- **Start/Pause 切换按钮是唯一点击入口。** 没有第二个按钮。录音停止靠 Over 按钮 → 这是**用户说完话主动停止**（"我说完了"），不是"暂停整个课程"。Over 和 Pause 是两个不同语义——Over 是"我这一轮说完了"，Pause 是"先停掉一切，等一下再继续"。
- **feedback 之后自动开下一轮（auto-play loop）是设计意图。** Desktop 实现了，mobile 没实现 → 这是 mobile 的 bug，不是 desktop 多写了。用户不该在听完反馈后还要点一下 "Next"。
- **mp3 → TTS → STT 顺序也是自动串行化的。** Desktop 有显式 serial 状态机（afplay_launch → tts_ready → tts_speak → stt），mobile 靠 Elixir guard_state 隐式实现。语义等价，但 desktop 的显式状态机更清晰。

这是整个 design-goals.md 的中心。所有之前发现的"脱节"（desktop 有 auto-play mobile 没有、desktop 有 serial 状态机 mobile 没有）都是 mobile 没有跟上这个核心公式。

### Apple HIG — native widgets

> *"移动端界面也是采用极简原则，用 Apple 标准界面设计。"*

Mobile shell follows **Apple Human Interface Guidelines**: native widgets,
system fonts, standard spacing. No bespoke UI patterns.

**两个分离的场景**

> *"选课和上课分开。"*

Two separate screens/scenes. They do NOT share a button, they do NOT share
a state machine. They are independent.

---

## 场景 A — 选课（Course Selection）

### 交互

> *"选课，用标准 widgets 做，选好之后，除非重选，或训练结束顺序自动进入下一课，否则保持不变。"*

- Standard iOS widgets (picker list, navigation, etc.) — no plushie/desktop patterns
- Once a lesson is selected: **course_id + lesson_id lock in place**
- Only two events change course selection:
  1. **User explicitly re-selects** (navigates back to course picker, picks different course/lesson)
  2. **Training completes** (all phrases done, drill reaches `CoachState.complete`) → auto-advance to next lesson in same course
- **上课界面的按钮不影响选课状态** — drilling button events never touch `course_id`/`lesson_id`

### 不变量

```
course_id / lesson_id are set once at lesson entry.
  ├── Training button events MUST NOT touch them
  ├── Stop / Pause MUST NOT touch them
  └── Only exit_lesson (back to picker) and auto-advance on complete clear them
```

### Desktop vs Mobile

Desktop currently has a sidebar with course/lesson picker + drill area on
the same screen. Mobile has **two separate screens** (navigation stack).
Both share the same domain — `coach_controller.start(lesson)`.

---

## 场景 B — 上课（Drill / Training）

### 按钮语义 — Start ↔ Pause

> *"上课，按钮只有一个，其 label Start 和 Pause（原来用词是 Stop）来回切换，当用户点击后，切换成另一个。"*

- **ONE button** — no Listen / Repeat / Over three-button flow
- Label flips between **Start** and **Pause**
- Click behavior: currently Start → becomes Pause. Currently Pause → becomes Start

### Start 语义

> *"Start 就是开始，如果新课程，新开始，如果中断的课程，从中断的地方继续。"*

- Fresh lesson → Start begins phrase 0
- Interrupted lesson → Start **resumes from where it left off** (phrase index,
  session state preserved; no reset)
- Start triggers the audio pipeline: mp3 clip (if exists) → TTS teacher voice →
  wait for user speech → STT → scoring → feedback → **auto-next-phrase**

### Pause 语义

> *"Pause 就是停下所有的训练活动。这是用户想要停下来，这是他的权力。"*

> *"Start 和 Pause 都是针对当下这一课的听说训练而言的。"*

- Pause = **stop ALL training activities NOW**
- User inalienable right to stop at any moment
- Pauses: mp3 playback, TTS speaking, STT recording, whisper transcription
- **Does NOT abandon the lesson** — course_id + lesson_id preserved
- Resume via Start → continues from interrupted phrase (NOT restarts lesson)

### Pause 按钮禁用条件 — 平台差异

> *"但是要看 mob 框架中，TTS 是否存在和桌面一样的情况，如果存在，那么当 TTS 即将输出以及输出过程中，Pause button is not enabled."*

> *"因为 tts 的输出，可能没那么容易刹车停下来。当然如果 mob 架构没有这个问题，就无需这样设计。"*

**桌面端问题**

Desktop `voice.speak` uses `os:cmd say` — **synchronous shell command, 5-10 seconds, CANNOT be interrupted**. Once `say` starts, the process blocks until complete. `os:cmd` port driver interaction + BEAM process kill crashes plushie Actor (verified commit 8ec38a8).

Therefore on desktop:

```
tts_speaking = True  →  Pause button DISABLED
                         (voice.speak worker running, can't kill it)
tts_speaking = False →  Pause button ENABLED
```

**移动端是否有同样问题？**

Mobile uses `Mob.Speech.speak(socket, phrase, voice: "en-US")` —
AVSpeechSynthesizer on iOS. Apple's TTS API IS interruptible via
`AVSpeechSynthesizer.stopSpeaking(at: .immediate)`.

**结论：mobile 端 Pause 按钮永远 enabled** — no TTS grace period needed.
This is a platform difference, NOT a design difference.

**之前 AI 的错误**

Previous AI implemented desktop-only guard (`drill_running`, `tts_ready_to_play`,
`tts_speaking` three guards) without documenting which parts are desktop
quirks and which parts are cross-platform design. Result: mobile shell got
zero guards of any kind, because the AI treated the desktop guards as
"plushie architecture" rather than "TTS backend limitation".

---

## 自动推进语义 — 已确认的设计意图

> *"自动才是符合设计的。后来出现的才是符合用户要求的。"*
> — owner, 2026-12-02

**结论：feedback 之后自动推进下一轮是设计意图。** Desktop 实现了
（`on_feedback_tts_done` → auto `coach_controller.speak()` → auto afplay → auto TTS），
mobile 没有实现（feedback 之后按钮停在 Start，等用户 tap）。这是脱节
问题 #C1 的一部分。

mobile 需要补上 auto-play feedback loop — 让反馈 TTS 朗读完之后自动
进入下一轮，用户不需要手动 tap。

---

## 架构约束

### 跨平台共享层（不能改）

```
src/speak_engl/
  content.gleam         — Phrase, Lesson, Scenario
  conversation.gleam    — Session, CoachPlan, next_turn
  coach_controller.gleam — start, speak, audio_done, tts_done, listen, stop, submit
  scoring.gleam         — score_attempt → Score
  language.gleam        — Language closed set
  wire.gleam            — JSON protocol
  mob_bridge.gleam      — MobSocket opaque + assign
```

Domain 是 pure Gleam，零 I/O，零 UI awareness。所有 orchestration
差异必须留在 platform adapter 层。

### Platform adapter 边界

| 能力 | Mobile (mob) | Desktop (plushie) |
|------|-------------|-------------------|
| TTS | `Mob.Speech.speak` — AVSpeechSynthesizer, **可中断** | `voice.speak` → `os:cmd say` — **阻塞不可中断** |
| TTS done 回调 | `{:speech, :fallback_done}` — 3s timer（原生 `:done` 不触发） | `AsyncEvent("tts_speak")` — worker 返回 |
| STT | `MobSpeech.listen/stop` — iOS 原生，**必须显式 stop 才给 :final** | `voice.await_capture` — ffmpeg + whisper NIF |
| mp3 播放 | （尚未实现 — mobile 现在跳过 mp3 直接 TTS） | `afplay` shell command + PID tracking |
| mp3 done | （同上） | `wait_for_pid` — `kill -0 pid` poll shell |
| 状态机 | Elixir `handle_info` + `guard_state` 隐式保护 | plushie `command.task` serial 链 + 三个显式 guard |
| 课程选择 | 独立 navigation stack（picker → drill） | sidebar + drill 同屏 |
| UI 框架 | mob.Elixir `use Mob.Screen` GenServer | plushie.Gleam Elm init/update/view |

### Mobile 特有架构事实（已验证）

来自 MOB_IOS_PHYSICAL_DEVICE_LESSONS.md（iPhone SE 2, iOS 27.0.1, 2026-11-10
真实设备测试）：

| # | 事实 | 来源 |
|---|------|------|
| M1 | **Mob.Screen 是 GenServer 不是 LiveView** — tap events 走 `handle_info({:tap, :tag}, socket)` 不是 `handle_event` | 物理设备验证 |
| M2 | **iOS STT 不会自动 finalize** — iOS recognizer 持续监听直到显式 `MobSpeech.stop(socket)`。必须 stop 才给 `{:speech, :final, text}` | 物理设备验证 |
| M3 | **Mob.Speech `{:speech, :done}` 回调不触发** — mob 0.9.27 iOS TTS 原生 `:done` 从不到达。workaround: `Process.send_after(self(), {:speech, :fallback_done}, 3000)` 3s timer | 物理设备验证 |
| M4 | **Text color 必须用 atom token 不是 hex string** — `:primary` / `:gray_500` / `:on_surface`。hex `"#0066cc"` 被静默忽略 | 物理设备验证 |
| M5 | **Info.plist 需要 BOTH NSMicrophoneUsageDescription + NSSpeechRecognitionUsageDescription** — 缺后者 STT 静默失败 | 物理设备验证 |
| M6 | **Mob.Permissions.request 发送 `{:permission, _capability, _result}`** — 必须有 catch-all `handle_info` 否则 FunctionClauseError → crash loop | 物理设备验证 |
| M7 | **Debug BEAM 日志在 Documents/beam_stdout.log** — 用 `xcrun devicectl device copy from` 拉取 | 物理设备验证 |

---

## 已知问题清单（之前 AI 遇到的，必须记住）

### 桌面特有（desktop-only）

| # | 问题 | 来源 | 状态 |
|---|------|------|------|
| D1 | `voice.speak` 用 `os:cmd say` — 同步阻塞 5-10 秒，不可中断 | VOICE_IO_ANALYSIS.md §2 | 架构限制，不可修复。desktop 必须用 Pause disabled guard |
| D2 | plushie `command.cancel` 在 `os_cmd` port driver worker 上 crash | stop_button_root_cause.md | ✅ Fixed commit 8ec38a8 |
| D3 | Stop 后旧 tts worker 继续跑 voice.speak（因为没被杀） | stop_button_root_cause.md | ✅ Fixed commit a2e0a67 — voice.speak spawn 移到 Actor handler |
| D4 | Actor event loop 阻塞（`os_cmd` 在 handler 里直接调用） | post_crash_refactoring_plan.md Q1 | ✅ Fixed commit 7ed6f06 — 全移到 `command.task` worker |
| D5 | Live wall clock 60fps 调 `os_cmd date +%s%3N` — 低效 | LESSONFLOW_AND_AUDIO_BACKEND.md | 未修 — 但 desktop 是 dev shell，优先级低 |
| D6 | plushie button 没有 disabled 属性 — 用 emoji label 暗示不可点 | post_crash_refactoring_plan.md Q4 | 未修 — 用户设计决策：desktop 可延后 |

### 跨平台脱节（cross-platform drift — 必须修）

| # | 问题 | 来源 | 严重程度 |
|---|------|------|----------|
| C1 | Desktop crash fix 40+ commits（714706b → HEAD）mobile 零跟进 | git log 分析 | **CRITICAL** — orchestration 层严重脱节 |
| C2 | Desktop 有显式 serial 状态机（afplay_launch→tts_ready→tts_speak→stt），mobile 没有 | git log 分析 | **HIGH** — 行为分歧 |
| C3 | Desktop 有 `on_feedback_tts_done` auto-play loop，mobile 没有 | git log 96f1672 | **HIGH** — 这就是用户说的"脱节" |
| C4 | Desktop 有三个 guard flag（drill_running / tts_ready_to_play / tts_speaking），mobile 没有 | git log | **MEDIUM** — 但有些是 desktop TTS 限制，mobile 不需要 |
| C5 | Desktop mp3 播放用 afplay shell + PID tracking，mobile 现在跳过 mp3 | LESSONFLOW_AND_AUDIO_BACKEND.md | **MEDIUM** — 产品差异还是遗漏？需确认 |

### 之前 AI 常犯的错误（GLEAM_PATTERNS_LEARNED_2026-11-17.md + post_crash_refactoring_plan.md Q5）

| # | 错误 | 文档来源 | 根因 |
|---|------|----------|------|
| A1 | 不遵守 GDLTDD — 直接写代码不先写 `////` 模块 doc 和 skeleton | Q5, Gleam patterns | "先实现再想设计" — 30+ commits 解决不了一个 crash |
| A2 | `Dynamic` 泄漏到模块边界 | Patterns §1 | 忘了 opaque type 隐藏 FFI handle |
| A3 | `@external` 定义重复（同一函数在 3 个文件里各写一份） | Patterns §2 | 忘了"一个 subsystem 一个 @external 模块" |
| A4 | 跨语言 FFI 用 PascalCase atom 匹配（`:StartTts` 永远匹配不到 Gleam 的 `start_tts`） | .trae/rules | 不知道 Gleam variant → BEAM snake_case atom 规则 |
| A5 | Elixir `cond do true -> fallback end` 处理 Gleam variant — 新变体被静默跳过 | .trae/rules | 不知道该用 Gleam exhaustive `case` |

---

## 边界条件清单（设计必须覆盖）

| # | 场景 | 期望行为 |
|---|------|---------|
| 1 | Fresh lesson → Start → phrase 0 | Start audio pipeline |
| 2 | Pause during mp3 playback | Kill audio, mark phrase interrupted, preserve state |
| 3 | Pause during TTS teacher voice | Desktop: disabled（D1 架构限制）. Mobile: `Mob.Speech.stopSpeaking` |
| 4 | Pause during STT recording | Mobile: `MobSpeech.stop` → 得到 final transcript；Desktop: whisper partial |
| 5 | Pause during whisper transcription | 等完成，submit 空或 partial |
| 6 | Resume after Pause | **Continue from interrupted phrase**, not restart lesson |
| 7 | Feedback 之后 | **Auto-play next phrase**（C3 要补 mobile） |
| 8 | Complete（所有 phrase 完成） | Show Complete + 自动进入下一课 |
| 9 | Exit lesson from picker | course_id + lesson_id 清，state reset |
| 10 | Exit lesson mid-drill | 同 — course/lesson 清，everything stops |
| 11 | Switch course mid-drill | **必须 blocked**（drill_running guard） |
| 12 | Rapid Start → Pause → Start | No crash, no overlap, clean state 每次 |
| 13 | App backgrounded during drill | System handles；BEAM supervisors 不该 crash |
| 14 | TTS done callback 超时 | Mobile: 3s fallback timer（M3）；Desktop: AsyncEvent 返回 |
| 15 | STT 静默超时 | Mobile: 显式 stop 或 10s auto-stop（REVIEW C13）；Desktop: VAD silence_timeout 8s |

---

## 实施原则

> *"整个桌面的课程逻辑等都在改，而 mobile 没改，显然是已经脱节了。逻辑和流程问题，不可能是只有桌面存在的。"*
> — owner, 2026-12-02

### PDCA + GDLTDD 强制流程

```
P:  用 planning skill 写 PDCA plan — 明确 scope、风险、verification gate
D:  每个模块:
    1. 写 //// 模块 doc（READS / WRITES / OWNs / MUST NOT）
    2. 写 /// 注解每个 type / field / pub fn
    3. 写 skeleton（todo as "..." body）
    4. 跑 gleam build --warnings-as-errors，把编译错误当 gap list
    5. 写测试（shape test → behavioural test）
    6. 填 body 一个函数一个函数
C:  gleam build + gleam test + gleam format --check + GetDiagnostics
A:  GDLTDD checker + dual-platform build（mobile + desktop 都过）→ commit
```

### 跨平台验证门控

**每个 commit 必须同时过：**
```bash
cd platforms/desktop  && gleam build --warnings-as-errors && gleam test
cd platforms/coach_spike && gleam build --warnings-as-errors && gleam test
```

### commit 粒度

**一主题一 commit，每 commit 必须通过 PRE-COMMIT checklist：**
1. `gleam build --warnings-as-errors` 双平台都过
2. `gleam test` 双平台都过
3. `gleam format --check` 过
4. commit message 解释 WHY（不是 WHAT）

详见 `.trae/rules/git-commit-workflow.md`。
