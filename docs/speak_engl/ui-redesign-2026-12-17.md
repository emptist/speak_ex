# UI Redesign — 2026-12-17

**Owner:** 用户
**Owner 原始反馈（verbatim）：**

> "UI设计没有按照我说的做，并且里面的widgets也是AI瞎编的不是mob自带的。那个滚动菜单，目前完全是AI瞎编的，是一个button做的，然后用了一个不知道哪里来的很大的菜单，好像desktop菜单一样的字体很大的菜单，可能也是AI自己弄的。"

> "Book Name | Lesson Name — 两个分别是 mobil 的滚动菜单，但是用户也可以左右翻动页面来选book，向左book1方向，向右book n方向；book1再向左滑动就是回到首页。上下滚动页面选课。"

> "widget本身可以呈现菜单，可以点选，这是一个途径。上下左右滚动页面，是第二个途径。第二个途径不需要点选！顶部的widgets自动更新选中的书和课，如果还需要点选岂不是乱套了。"

> "向左滑，如果是指手指向左的话，实际是向右翻，也就是去book N方向；手指向右滑，才是向左翻，向book 1方向以及首页方向。"

---

## Owner 设计意图（一字不差的结构）

### Lesson & Coaching 合并成一个 Screen（没有分层 nav stack）

首页选完教程 → 进入一个**单独的 LessonListAndCoaching Screen**，整个训练期间都在这个 screen 里。

```
┌───────────────────────────────────────────────────┐
│ Book Name header widget    │    Lesson Name header │ ← 两个独立 header widget
│ 横向 scrollable 点选都行     │    纵向滚动同步更新   │
├───────────────────────────────────────────────────┤
│                                                   │
│  [当前 sentence 一句 — 只显示这一句]                │  ← lesson contents 区
│                                                   │
├───────────────────────────────────────────────────┤
│  其他 stuff（feedback, 中间区）                      │
├───────────────────────────────────────────────────┤
│  bottom status line                                │
│  Speak / Pause button                              │
└───────────────────────────────────────────────────┘
```

### 两种浏览途径（二选一，都行，同步更新）

| 途径 | 交互 | Mob 事件 | 更新什么 |
|---|---|---|---|
| **途径 ① — 点选 widgets** | 点 Book widget 里的书 → 自动切 Lesson widget；点 Lesson widget 里的课 → 切 sentence | `{:select, id, index}` | `:book_index`, `:lesson_index`, `:phrase_index` |
| **途径 ② — 滚页面（不点选）** | 手指向上/下滑 lesson 列表 → 自动切 lesson | `:scrolled_past`, `:top_reached`, scroll position | `:lesson_index`, `:phrase_index` |
| | **手指向右滑**（内容向左翻）→ 向左翻书 | `{:swipe_right, _}` | `:book_index - 1`；book_index == 0 → `pop_screen` 回首页 |
| | **手指向左滑**（内容向右翻）→ 向右翻书 | `{:swipe_left, _}` | `:book_index + 1`；book_index == max → 停住（不循环）|

### 关键约束（owner 明确说的）

1. **widgets 自动更新选中状态** — 滚动途径**不需要点选**，顶部 Book/Lesson widget 显示的是 "当前滚动到的位置"
2. **book1 向右滑 = 回到首页** — 唯一触发 nav pop 的边界条件
3. **lesson contents 只显示当前一句** — 不是所有 phrases，只渲染 `phrase_index` 那一条
4. **book widget = 横向滚动菜单** — 不是 button + action_sheet，是 inline scroll，字体应该是 mobile 大小，不是 desktop 菜单那样大
5. **lesson widget 同步更新** — 切书后自动重置 lesson_index = 0

### 之前 AI 瞎编的 vs owner 要的

| AI 瞎编 | Owner 要 | 为什么错 |
|---|---|---|
| `button("Courses", :browser_back)` + `text(browser_title)` + `book_chooser button → action_sheet` | Book Name 横向 scroll widget + Lesson Name widget | AI 用了 action sheet modal（像 desktop 菜单），不是 inline 滚动 |
| 完整 lesson contents（所有 phrases 渲染）| 只渲染当前 phrase_index 那一句 | AI 把 lesson list 和 sentence 区混了 |
| `handle_info({:tap, :choose_book}) → Mob.Alert.action_sheet` | `handle_info({:swipe_right, _})` 改 book_index，`handle_info({:select, :book, i})` 改 book_index | 事件入口完全错了 |
| `render_lessons` + `render_coaching` 两个独立 render 函数（两个 screen）| 一个 LessonListAndCoaching screen 内部合成 | AI 做了 nav 分层，owner 要单层 |

---

## Mob 官方能力对照（全部来自 mobframework.com + components.md + renderer.ex 实测）

### ✅ Mob 原生支持

| 能力 | 官方来源 | 实现方式 |
|---|---|---|
| 横向 scroll | components.md:287 `axis: "horizontal"` | `%{type: :scroll, props: %{axis: "horizontal"}}` |
| 纵向 scroll（lesson 列表）| components.md 默认 | `%{type: :scroll, props: %{}}` |
| swipe gesture 事件 | renderer.ex:671-684, native_input.ex:18 | `props: %{on_swipe_left: {self(), :next_book}, on_swipe_right: {self(), :prev_book}}` |
| 列表点选 | components.md:525 `:list id` | `handle_info({:select, id, index}, socket)` |
| scroll 到达边界 | native_input.ex:19 stream | `:top_reached`, `:scrolled_past`, `:scroll_began`, `:scroll_ended`, `:scroll_settled` |
| scroll 位置查询 | mobframework.com Mob.Test section | `Mob.Test.scroll_info/2` 返回 offset/content/viewport |
| nav pop（回首页）| mobframework.com Navigate section | `Mob.Socket.pop_screen/1` |
| 只渲染当前 phrase | Elixir `Enum.at(phrases, index)` | 纯 Elixir 逻辑 |

### ⚠️ Mob 支持但需要自己写（没有官方 examples）

| 需求 | 为什么 | 解法 |
|---|---|---|
| 滚动 position 变化 → 自动切 lesson_index | Mob 没有 built-in "scroll-to-item" 自动 select | 监听 `:scroll_ended` + 调用 `Mob.Test.scroll_info` 读 offset → 算 index |
| 横向 scroll 到边界 → 自动翻书 | 没有 built-in overscroll action | `:top_reached` on horizontal scroll + 手动 `book_index + 1 / -1` |
| Book widget 点选 + 自动高亮 | 需要 state 里有 `:book_index` | Elixir 记录，每个 book box 根据 book_index == i 改变 `background` |

### ❌ Mob 没有，需要第三方插件

| 需求 | 现状 | 解法 |
|---|---|---|
| PageView/Pager 组件（自动按页翻，snap-to-item）| Mob core 没有 | mob_mishka 可能有，但 hexdocs 没列 — 需查 |
| Horizontal scroll 原生 tab-indicator（滚动时 tab 跟着走）| MishkaTabs 是 tap-to-select，没说 scroll-sync | 自己用 scroll position 算当前 tab |

---

## 实现计划（GDLTDD）

**Task 1 — 结构重组：合并 render_lessons + render_coaching 为一个 render_lesson_and_coaching**
- RED test: 写 `lesson_and_coaching_screen_test.exs`，断言 render 出来的是**单一 column**，包含所有 4 个区（BookWidget, Sentence, Feedback, Button）
- GREEN: 写 `defp render_lesson_and_coaching(assigns)` 合成树
- delete: `render_lessons/1`, `lesson_list/2`, `lesson_list_content/2`, `book_chooser/1`
- delete: `handle_info({:tap, :browser_back})`（home 回退改为 swipe）

**Task 2 — Book 横向 scroll widget**
- RED test: 断言 render tree 里 `type: :scroll, props: %{axis: "horizontal"}`，children 是 book boxes
- GREEN: 写 `defp book_horizontal_widget(books, current_index, tap_handler)`
- 每个 book box 根据 `current_index == i` 改变 `background: :surface_raised` vs `background: :surface`

**Task 3 — Sentence 单句渲染**
- RED test: 断言 lesson contents 区只渲染 **一条** `text`（不是完整 phrases 列表）
- GREEN: 写 `defp sentence_card(phrase)` 只取 `Enum.at(phrases, assigns[:phrase_index] || 0)`

**Task 4 — Swipe handler（途径 ② 的核心）**
- RED test: 断言 book box 上有 `on_swipe_left` + `on_swipe_right` props；写单元测试 `handle_info({:swipe_left, _}, socket)` → book_index + 1 → browser state 更新
- GREEN: 写两个 handler clause；book_index == 0 + swipe_right → `Mob.Socket.pop_screen/1`
- 注意 Elixir renderer.ex 里 `{:on_swipe_left, {pid, tag}}` 序列化方式 — 先写 probe 确认 tag 是什么（`{:swipe_left, tag}` 还是 `{:tap, :swipe_left, tag}`）

**Task 5 — Scroll → 自动切 lesson（途径 ②）**
- RED test: 监听 scroll 事件 handler，验证 scroll offset 超过阈值 → lesson_index + 1
- GREEN: 在 `handle_info({:scroll, tag, payload}, socket)` 里读 offset，算 lesson_index，更新 assigns
- 这个复杂 — 可能需要先写 mob_nif scroll_info probe 确认 payload 结构

**Task 6 — Gleam browser domain 适配**
- Gleam 层需要：`browser_current_book_index` / `browser_set_book_index(i)` / `browser_current_lesson_index` / `browser_set_lesson_index(i)`
- 按 gleam-conventions.md R1 — 先读 gl-center + docs/gleam-thinking-core 再写

**Task 7 — 全设备测试**
- deploy native → mob.connect → 跑完整自动化（swipe gesture、scroll 到边界、book1 向右滑回首页）
- capture screenshots + beam_stdout.log
- artifact → `.tmp/device-logs/2026-12-17-redesign/`

---

## Owner decisions (resolved 2026-12-17)

| 编号 | 决定 | Owner verbatim / 依据 |
|---|---|---|
| **P-01 ✅** | **不循环。到最后一册停住。只有一册（如英语900句）的话不动。** | "手指向左滑，书从第一册 到 第二册 到 第三册，到最后一册，或者说只有一册…那么不动了，因为没有更大的一册了。" |
| **P-02 ⏳** | **待定** — 实现时先按"停住，保留在最后一课，让用户手动切书"做 | 第一次实现不猜，等 Task 5 完成后测一下再说 |
| **P-03 ⏳** | **待定** — 实现时加 `:scrolled_past` 事件监听，scroll 到边界自动 snap 到最近的 book | Mob 没有内置 snap，我们自己在 scroll_end 后对齐 |
| **P-04 ✅** | **两种途径都要。点选当然可用（因为有些用户不会滚）；手势是第二种。** | "已经说了整页上下左右翻滚，是第二种切换方式…因此，正常的点选当然是需要的，因为有些用户不会 左右上下滚动。" |

### Swipe 方向映射（owner 确认，与 Mob 原生 prop 对齐）

| Owner 描述 | Mob render prop | Elixir handler | book_index 变化 |
|---|---|---|---|
| 手指**向左**滑（内容向右翻）→ 1→2→3→N | `on_swipe_left` | `{:swipe_left, _}` | `book_index + 1`；到 max 不动 |
| 手指**向右**滑（内容向左翻）→ 4→3→2→1→首页 | `on_swipe_right` | `{:swipe_right, _}` | `book_index - 1`；变 0 → `Mob.Socket.pop_screen/1` 回首页 |

首页本身不支持左右滚动（没有 book widget）— 只有选完 course 进入 LessonListAndCoaching screen 后才有横向翻书。

---

## 绝对不能再犯的错误

1. **不能让 AI 瞎编 widget** — 先查 mobframework.com 和 components.md，找不到再查 mob_mishka，找不到再自己在 Elixir render tree 里搭
2. **不能做分层 nav stack** — LessonListAndCoaching 是单层 screen，book/lesson 是内部 state
3. **不能把 scroll menu 做成 action sheet / button + modal** — 横向 scroll 就是 Mob core 原生支持的 `axis: "horizontal"`
4. **不能忘记 GDLTDD** — 每个 Task 都 RED → GREEN → gates → focused commit
5. **不能不问 owner 就假设 scroll_to_item 行为** — Task 5 必须先写 probe 确认 payload 结构
