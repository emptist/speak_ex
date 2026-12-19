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
├── lib/speak_ex/                 # Elixir business code (all UI + domain + storage)
│   ├── app.ex                    # Mob.App entry point
│   ├── home_screen.ex            # Home screen
│   ├── theme_bar.ex              # Theme bar
│   ├── showcase/                 # mob_mishka component showcase (scaffold, safe to delete)
│   └── ...
├── test/                         # ExUnit tests
├── ios/  android/                # Native templates (mix mob.new generated, rarely touched)
├── mob.exs                       # Mob plugins / styles / permissions config
├── priv/repo/migrations/         # ETF storage migrations
└── mix.exs
```

No `src/`, no `gleam.toml`, no dual ebin mirroring — pure Elixir, one toolchain.

## Relationship with speak_engl

`speak_engl` (Gleam + Mob) is **archived**. It served as the prototype and source of truth for product scope (English coach, course browsing, selector UI, learning-history backend), but all active development now happens in `speak_ex`.

## Current Status

- ✅ `mix mob.new speak_ex` scaffold complete
- ✅ Path deps point to speak_engl's local hex cache (mob 0.9.42 / mob_mishka 0.2.1)
- ✅ `mix compile --warnings-as-errors` passes
- ⚠️ `mix test` 63/65 — two failures come from scaffold showcase (depends on mob_themes / mob_camera which are skipped for now). Cleaned up or enabled in a follow-up session.
- ⏳ Business logic (Book · Lesson native selectors, ETF persistence, resume-last-session hook) coming next, test-first.

## Architecture Decision Records

- **Why Elixir over Gleam** — the full rationale behind moving away from a Gleam domain + Elixir shell is in [docs/why-elixir.md](docs/why-elixir.md).

## AI Coding Guidelines

`AGENTS.md` contains the Mob framework developer guide (`~MOB` sigil, event model, deploy flow, etc.). Read it before making changes.
