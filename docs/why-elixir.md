# Why Elixir Instead of Gleam

The sibling project `speak_engl/` uses a **Gleam domain layer + Elixir Mob shell** architecture. That experiment ran into several structural frictions that made pure Elixir the better choice for this follow-up.

## Pitfalls from the Gleam + Mob Combo

### 1. Mob macros are Elixir-only

`~MOB`, `use Mob.App`, and `use Mob.Screen` are Elixir macros that Gleam cannot call directly. The only viable arrangement is a very thin Elixir host wrapping Gleam modules — which means the UI layer (all screens, theme bar, event handlers) lives in Elixir anyway, with Gleam reduced to a small pure-data domain layer.

### 2. Two build artifact trees

Gleam compiles to `build/dev/erlang/<pkg>/ebin/`, while Mix produces `_build/<env>/lib/<pkg>/ebin/`. Elixir's `@external` helper cannot see Gleam modules during `gleam test`, so we added a `mix/tasks/gleam.mirror.ex` shim just to keep both trees in sync. This added a fragile build step with no user-facing benefit.

### 3. Erlang error handling boundary

`binary_to_term` raises on bad input on the Erlang side, but Gleam has no mechanism to catch Erlang errors. We had to write an Elixir `safe_decode` boundary function and make sure every Gleam call path funneled through it — a leaky abstraction that added cognitive overhead.

### 4. Dual tooling overhead

Two lock files (`gleam.toml` / `manifest.toml` and `mix.exs` / `mix.lock`), two compile steps, two test runners (`gleeunit` + `ExUnit`), two sets of formatter configs. Every CI and local-dev loop had to account for both.

## Why Elixir Wins Here

Mob already abstracts away the iOS / Android rendering layer, so the main value proposition of Gleam — **"cross-platform shared code"** — yields no incremental benefit inside a Mob app.

On the AI-coding side, Elixir training data is more abundant, and the macro / OTP boundary is well understood by modern models. The result is that AI-written Elixir tends to be more reliable and needs fewer manual corrections than AI-written Gleam.

## Decision

This project (`speak_ex`) is therefore **pure Elixir all the way down**: UI, domain logic, storage, and tests. No `src/`, no `gleam.toml`, no dual ebin mirroring — one toolchain, one mental model.
