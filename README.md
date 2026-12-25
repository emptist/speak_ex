# speak_ex — English Speaking Coach App (Mob · Elixir)

> Pure Elixir + Mob app that teaches English conversation skills. The production successor to `speak_engl/` (Gleam, archived), keeping the same product scope with a single-language toolchain.

## Tech Stack

| Layer | Technology |
|---|---|
| Framework | Mob (Elixir), native SwiftUI / Compose rendering |
| UI Components | mob_mishka (select, combobox, segmented_control, tabs, accordion, … 75+ composites) |
| Storage | ETF (`term_to_binary` / `binary_to_term`), append-only, no database |
| Testing | ExUnit |
| Code Quality | Credo + ex_slop |

## Quick Start

```sh
# Dependencies are pinned via path deps into speak_engl's local cache
# (Hex fetch for Mob packages times out in this environment)
mix deps.get
mix compile --warnings-as-errors
mix test

# First-time deployment (native code has not changed — skip if you only touch BEAM)
mix mob.deploy --native

# Daily development loop
mix mob.deploy                    # BEAM-only push to a connected iPhone
mix mob.watch                     # Auto-push on file change
mix mob.devices                   # List available devices
```

After the first deploy, find your iPhone UDID with `xcrun devicectl list devices`, then export `DEVICE_ID="..."` to target it explicitly:

```sh
export DEVICE_ID="00008020-..."
mix mob.deploy --ios --device "$DEVICE_ID"
```

## Project Structure

```
speak_ex/
├── lib/speak_ex/
│   ├── app.ex                    # Mob.App entry point
│   ├── home_screen.ex            # Home screen (Start button + Resume card)
│   ├── theme_bar.ex              # Theme bar
│   ├── domain/
│   │   ├── safe_decode.ex         # ETF magic byte + decode boundary
│   │   ├── course.ex              # Course / Dialogue / Turn / Lesson / Phrase structs
│   │   └── study_history.ex      # StudyHistory.Event + resume logic (pure)
│   ├── storage/
│   │   └── etf_store.ex          # Length-prefixed append-only ETF frame store
│   ├── material/
│   │   └── loader.ex              # Parse transcripts → Dialogue / Lesson structs
│   ├── screens/
│   │   ├── course_picker.ex       # Step 1: pick a clinical category
│   │   ├── lesson_picker.ex       # Step 2: pick a lesson in that category
│   │   └── coaching_screen.ex    # Active coaching loop (audio playback)
│   ├── study_history_store.ex     # Wire-up: StudyHistory domain ↔ EtfStore
│   ├── showcase/                 # mob_mishka component showcase
│   └── repo.ex                   # Ecto SQLite3 (kept for future features)
├── priv/assets/
│   ├── transcripts/              # 272 dialogue .txt files (hard-linked from speak_engl)
│   └── split/                    # 10,938 turn-level mp3 + manifest.etf files
├── test/                         # ExUnit tests
├── ios/  android/                # Native templates (mix mob.new generated)
├── docs/                         # Architecture docs + ADRs
└── mix.exs
```

No `src/`, no `gleam.toml`, no dual ebin mirroring — pure Elixir, one toolchain.

## Relationship with speak_engl

`speak_engl` (Gleam + Mob) is **archived**. It served as the prototype and source of truth for product scope (English coach, course browsing, selector UI, learning-history backend), but all active development now happens in `speak_ex`.

## Current Status

- ✅ **Full coaching loop** — CoursePicker → LessonPicker → CoachingScreen
- ✅ **Real audio playback** — Mob.Audio plays turn-level mp3 from `split/{ID}/`
- ✅ **Study history persistence** — ETF append-only store, auto-resume on app start
- ✅ **Material loader** — parses 272 transcripts into Course/Lesson/Phrase domain structs
- ✅ **108/108 tests passing**, zero compile warnings
- ✅ `priv/assets/` hard-linked from speak_engl (not committed — `.gitignore`d)
- ⏳ **R4 next** — Real device iOS deploy + STT scoring (mob_speech plugin)

## Architecture Decision Records

- **Why Elixir over Gleam** — the full rationale behind moving away from a Gleam domain + Elixir shell is in [docs/why-elixir.md](docs/why-elixir.md).

## AI Coding Guidelines

`AGENTS.md` contains the Mob framework developer guide (`~MOB` sigil, event model, deploy flow, etc.). Read it before making changes.
