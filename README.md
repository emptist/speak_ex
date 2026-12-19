# speak_ex — 英语口语教练 App (Mob, Elixir-only)

> 与 `speak_engl/` 平级的新项目，用 **纯 Elixir + Mob** 重写 speak_engl 的功能。

## 为什么不用 Gleam

前一个项目 `speak_engl/platforms/coach_spike/` 用了 Gleam domain + Elixir Mob shell，踩了很多坑：

- `~MOB` / `use Mob.App` / `use Mob.Screen` 是 Elixir macro，Gleam 结构上无法调用，只能写极薄的一层 Elixir 宿主
- 侧效果：两套构建产物目录（Gleam `build/dev/erlang/<pkg>/ebin/` vs Mix `_build/<env>/lib/<pkg>/ebin/`），Elixir `@external` helper 在 gleam test 里根本看不到，加了 `mix/tasks/gleam.mirror.ex` 才兜底
- `binary_to_term` 在 Erlang 侧 raise，Gleam 没有 catch Erlang error 的能力，必须额外写 Elixir safe_decode boundary
- 双锁文件（gleam.toml/manifest.toml + mix.exs/mix.lock）、双编译步骤、双测试栈（gleeunit + ExUnit）

Mob 已经把 iOS/Android 抽象掉了，Gleam "跨平台共享"的收益在 mob app 里拿不到增量；而 AI 写 Elixir 比 Gleam 更稳（训练材料多，macro/OTP 边界更清晰）。所以这里直接 Elixir 走到底。

## 技术栈

| 层 | 技术 |
|---|---|
| 框架 | Mob (Elixir)，原生 SwiftUI / Compose 渲染 |
| UI 组件 | mob_mishka（select/combobox/segmented_control/tabs/accordion/… 75+ composites） |
| 存储 | ETF（Erlang `term_to_binary`/`binary_to_term`），append-only，无数据库 |
| 测试 | ExUnit |
| 代码检查 | Credo + ex_slop |

## 快速开始

```sh
# 依赖已经通过 path 指向 speak_engl/platforms/coach_spike/deps/
# （本机 Hex fetch mob 持续 timeout，用本地缓存）
mix deps.get
mix compile --warnings-as-errors
mix test

# 第一次部署（原生代码未动过，可跳过 —— 只改 BEAM）
mix mob.deploy --native

# 日常开发
mix mob.deploy                    # BEAM-only 推送到已连接的 iPhone
mix mob.watch                     # 自动监听文件变化推送
mix mob.devices                   # 列出可用设备
```

首次部署后用 `xcrun devicectl list devices` 查 iPhone UDID，设 `export DEVICE_ID="..."` 再跑 `mix mob.deploy --ios --device "$DEVICE_ID"`。

## 项目结构

```
speak_ex/
├── lib/speak_ex/                 # Elixir 业务代码（全部 UI + domain + storage）
│   ├── app.ex                    # use Mob.App 入口
│   ├── home_screen.ex            # 首页
│   ├── theme_bar.ex              # 主题栏
│   ├── showcase/                 # mob_mishka 组件 showcase（脚手架生成，可删）
│   └── ...
├── test/                         # ExUnit 测试
├── ios/  android/                # 原生模板（mix mob.new 生成，基本不碰）
├── mob.exs                       # Mob 插件/样式/权限配置
└── mix.exs
```

没有 `src/`、没有 `gleam.toml`、没有两套 ebin 镜像 —— 纯 Elixir 一条线。

## 与 speak_engl 的关系

speak_engl 保持现状（Gleam + Mob），继续跑。speak_ex 是并行新项目，功能定位一致（英语教练、课程浏览、选择器、学习历史暗线），实现不同。哪个跑得好往哪个加功能，不会互相阻塞。

## 当前状态

- ✅ `mix mob.new speak_ex` 脚手架完成
- ✅ path deps 指向 speak_engl 本地 cache（mob 0.9.42 / mob_mishka 0.2.1）
- ✅ `mix compile --warnings-as-errors` 通过
- ⚠️ `mix test` 63/65 — 两个失败来自 scaffold 自带 showcase（依赖 skip 掉的 mob_themes / mob_camera），下个 session 再清理或启用对应插件
- ⏳ 业务逻辑（Book | Lesson 原生选择器、ETF 持久化暗线、回归上次课时）下个 session 按 GDLTDD 写

## AGENTS.md

`AGENTS.md` 里已经有 Mob 框架的 AI 开发者指南（`~MOB` sigil、事件模型、部署流程等），先读它再动手。
