# AGENTS.md: speak_ex

SpeakEx is a [Mob](https://hexdocs.pm/mob) app: Elixir on the BEAM,
running on the phone, rendering native SwiftUI / Jetpack Compose views. Screens
live in `lib/speak_ex/`; `lib/speak_ex/app.ex` starts the app.

## Where Mob's docs are

Read the docs for the mob version this app actually uses, in this order:

1. **`deps/mob/guides/*.md` and `deps/mob/usage-rules.md`**, after `mix deps.get`.
   These match the installed version exactly. (With a `path:` dependency on
   mob, read that checkout's `guides/` instead.)
2. **https://hexdocs.pm/mob/llms.txt**, the index of every page. Each page is
   also served as Markdown at `https://hexdocs.pm/mob/<page>.md`, e.g.
   https://hexdocs.pm/mob/screen_lifecycle.md. Hexdocs shows the latest
   release; check `mix.lock` if behaviour differs.
3. **`mix hex.docs fetch mob`** for offline docs, written to
   `~/.hex/docs/hexpm/mob/<version>/`.
4. **IEx**: `iex -S mix`, then `h Mob.Socket.start_async` (any module or
   function).

Guides to start with: `getting_started`, `screen_lifecycle` (including async
loading with `start_async/3` / `handle_async/3`), `components`, `events`,
`navigation`, `testing` (`Mob.ScreenCase`), `coming_from_liveview`.

## Rules for this app

- Load data asynchronously with `Mob.Socket.start_async/3` and handle the result
  in `handle_async/3` (LiveView's `start_async`; `assign_async` is a `:loading`
  assign plus `start_async`). Never a bare `Task.async` in a screen.
- Long or paginated lists use `<LazyList>` with `on_end_reached`. Mob has no
  `stream`.
- Write UI with the `~MOB` sigil.
- Test screens with `Mob.ScreenCase` (`mount_screen`, `render_event`,
  `render_info`, `render_async`).

If you use [usage_rules](https://hexdocs.pm/usage_rules), `mix usage_rules.sync`
picks up `deps/mob/usage-rules.md`.

## Pre-Push Safety Checklist

**Run this before every `git push`. Do not skip.**

1. **No secrets or private data in diff.** Search for: API keys, tokens, real
   Team IDs, UDIDs, Apple IDs, emails, IPs, phone numbers. Use placeholder
   values in docs and code examples.
2. **No hidden folders accidentally tracked.** Run `git status --short` and
   confirm nothing under `.trae/`, `.workbuddy/`, `.vscode/`, `.idea/`,
   `.elixir-tools/`, `.crush/`, `.tmp/` is staged.
3. **Build passes.** `mix compile --warnings-as-errors`. If warnings exist,
   fix them — this is a hard gate.
4. **Tests pass.** `mix test` — the scaffold showcase failures from
   `mob_themes` / `mob_camera` being skipped are known and acceptable, but
   all project tests must be green.
5. **Credo clean.** `mix credo suggest` — address any "consistency" or
   "readability" issues introduced by your changes.
6. **.gitignore sanity.** New generated files? New secrets? If yes, add them
   to `.gitignore` before pushing.
