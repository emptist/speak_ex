# Mob iOS Physical Device — Lessons Learned

> Date: 2026-11-10 — iPhone SE 2 (豆浆先生), iOS 27.0.1, mob 0.9.27, mob_speech 0.1.1
>
> This doc is a debugging reference. Every item here bit us during a single
> day of physical-device bring-up. If you hit one of these, the fix is here.

---

## Bug 1 — App crashes on launch: FunctionClauseError, `{:permission, ...}`

**What happened**: App installed and launched. Apple permission dialogs appeared. User tapped "Allow" on microphone and speech recognition. App immediately crashed.

**Root cause**: `Mob.Permissions.request(socket, :speech)` sends `{:permission, :speech, :granted}` as a GenServer message back to your screen module. Our screen didn't have a `handle_info` clause for this — it fell through to mob's catch-all (which apparently doesn't exist or crashes). Six restarts in 10 seconds → mob gave up → app terminated.

**Fix**: Add this to EVERY Mob.Screen that calls `Mob.Permissions.request`:

```elixir
def handle_info({:permission, _capability, _result}, socket) do
  {:noreply, socket}
end
```

**Verification**: After adding the clause, app stayed open through both permission prompts.

---

## Bug 2 — "Speaking..." text invisible after TTS starts

**What happened**: Tap Listen → button spacing shifted (something rendered above them) but no visible text appeared. TTS audio worked fine.

**Root cause**: `Mob.Screen`'s text renderer accepts ATOM tokens for `text_color`, not hex strings. `text("Speaking...", 16, "#0066cc")` — the hex string was silently ignored. Text rendered with no color (transparent or default-invisible).

**Fix**: Use atom tokens:

```elixir
# WRONG: text("Speaking...", 16, "#0066cc")
# RIGHT: text("Speaking...", 16, :primary)
```

**Known tokens** (from deps/mob source grep):
- `:primary` — accent color
- `:gray_500` — muted text  
- `:on_surface` — default foreground

---

## Bug 3 — STT records forever, never delivers final

**What happened**: Tap Start Speaking → STT recorded partials continuously ("Hello" → "Hello how" → "Hello how are you" → "Hello how are you hello" → ...). Never stopped, never sent `:final`.

**Root cause**: iOS recognizer stays in continuous listening mode until you explicitly stop it. No auto-finalize on silence (unlike some Android recognizers). We never called `MobSpeech.stop/1`.

**Fix**: Two approaches, both work:

```elixir
# Approach A — user-tapped toggle
def handle_info({:tap, :listen}, socket) do
  if socket.assigns.status == "recording" do
    socket = MobSpeech.stop(socket)       # ← this triggers final
    {:noreply, Mob.Socket.assign(socket, :status, "listening")}
  else
    socket = MobSpeech.listen(socket, language: "en-US")
    {:noreply, Mob.Socket.assign(socket, :status, "recording")}
  end
end

# Approach B — auto-stop on silence (requires tracking last-partial time)
```

**Complete STT lifecycle on iOS**:
```
{:speech, :state, :listening}   → recording started
{:speech, :partial, "Hello"}   → interim (repeat N times)
{:speech, :partial, "Hello how are you"}
MobSpeech.stop(socket)          → user or silence timer triggers this
{:speech, :state, :processing}  → NIF processes audio (1-2s)
{:speech, :final, "Hello how are you"}  → the actual result
{:speech, :state, :idle}       → session done
```

**Verified**: Full round-trip captured in beam_stdout.log.

---

## Bug 4 — `{:speech, :done}` TTS callback never fires

**What happened**: `Mob.Speech.speak/3` produced audible speech through the iPhone speaker, but the `{:speech, :done}` event (which mob's docs imply should fire when TTS completes) never arrived. App stayed stuck in "speaking" state indefinitely.

**Root cause**: Mob 0.9.27's iOS TTS implementation apparently doesn't send `{:speech, :done}`. This is either a mob bug or an iOS platform limitation (AVSpeechSynthesizerDelegate callbacks might not map cleanly through the NIF).

**Workaround**: Fallback timer:

```elixir
def handle_info({:tap, :speak}, socket) do
  socket = Mob.Speech.speak(socket, phrase, voice: "en-US")
  Process.send_after(self(), {:speech, :fallback_done}, 3000)  # ← 3s
  {:noreply, socket}
end

def handle_info({:speech, :fallback_done}, socket) do
  if socket.assigns.status == "speaking" do
    {:noreply, Mob.Socket.assign(socket, :status, "listening")}
  else
    {:noreply, socket}
  end
end
```

3 seconds was chosen for short phrases ("Hello, how are you?" is ~1.5s of TTS). Adjust based on your content.

---

## Bug 5 — NSSpeechRecognitionUsageDescription missing from Info.plist

**What happened**: After fixing the permission-handle_info crash, app stayed open but STT did nothing — no permission dialog, no events, no errors. Complete silent failure.

**Root cause**: mob scaffold generates only `NSMicrophoneUsageDescription` (for audio recording). iOS STT needs BOTH:
1. `NSMicrophoneUsageDescription` — to access the microphone
2. `NSSpeechRecognitionUsageDescription` — to use the Speech Recognition framework

Without #2, iOS silently refuses all speech recognition requests. No error, no dialog, nothing.

**Fix** (in `ios/Info.plist`):
```xml
<key>NSMicrophoneUsageDescription</key>
<string>CoachSpike uses the microphone for speech recognition.</string>
<key>NSSpeechRecognitionUsageDescription</key>
<string>CoachSpike uses speech recognition to transcribe your spoken practice attempts.</string>
```

Requires `--native` rebuild (Info.plist is part of the native bundle, not beam files).

---

## Bug 6 — mob_doctor demands Zig 0.17.0 exactly; brew gives 0.17.1

**What happened**: `mix mob.doctor` shows ❌ for Zig version mismatch. Panic ensues thinking native build will fail.

**Root cause**: mob_doctor's version check is overly strict. The actual Zig cross-compile in mob_dev doesn't require exact 0.17.0 — it works fine with any 0.17.x.

**Fix**: `brew install zig` and ignore doctor's Zig ❌. Deploy succeeds.

---

## Bug 7 — Free Apple ID: UDID registration fails on Apple Developer Portal

**What happened**: Apple Developer Portal → Certificates, Identifiers & Profiles → Devices → Register Device → "Access Unavailable". Can't add the UDID manually.

**Root cause**: Free Apple IDs have very limited Apple Developer Portal access. Manual device registration is one of the blocked features.

**Workaround**: Open Xcode → create a trivial one-file iOS project → select your iPhone from the device picker → Cmd+R (Run). Xcode auto-registers the UDID for free accounts. Then back to terminal:
```sh
mix mob.provision   # now succeeds — UDID is known
```

---

## Bug 8 — GitHub OTP runtime download blocked

**What happened**: `mix mob.install` times out trying to download `otp-ios-device-d199a49a.tar.gz` from GitHub releases. Trae sandbox curl also blocked.

**Root cause**: Network egress restriction (corporate VPN or sandbox policy).

**Fix**: Download manually via browser:
1. Open `https://github.com/GenericJam/mob/releases`
2. Find tag `otp-d199a49a`
3. Download the `.tar.gz` file → macOS Safari auto-gunzips to `.tar`
4. Extract into `~/.mob/cache/otp-ios-device-d199a49a/`

---

## Bug 9 — Sandbox blocks `File.chmod!` + provenance xattrs

**What happened**: From Trae sandbox, `mix mob.deploy --ios` fails with permission errors on `~/.mob/dist_cookies`. Native `--native` builds succeed, but fast BEAM push fails intermittently.

**Root cause**: macOS sandbox (System Integrity Protection + Trae's security model) restricts Elixir's `File.chmod!` on files with provenance extended attributes. These get set when files are downloaded/extracted under sandbox.

**Fix**: Run deploy commands from your own terminal, not Trae sandbox. Or:
```sh
xattr -cr ~/.mob/dist_cookies   # strip provenance xattrs
rm -rf ~/.mob/dist_cookies     # better: just delete
```

---

## Bug 10 — Fast deploy aborts on missing bootstrap beam after Elixir/Gleam compile mix

**What happened**: After overlaying Gleam modules onto the scaffold, `mix mob.deploy --ios` (fast push) fails with:
```
active Mix compile output missing required application bootstrap:
_build/dev/lib/coach_spike/ebin/coach_spike.beam
```

**Root cause**: Fast deploy validates that the previous native build's bootstrap beam exists. If you wiped `_build` or the beam path shifted, validation fails.

**Fix**: Run `mix mob.deploy --native --ios` (full rebuild skips this check).
The bootstrap beam is now produced automatically — the `:gleam` compiler task in
`platforms/coach_spike/mix.exs` mirrors `build/dev/erlang/*/ebin` into
`_build/dev/lib/*/ebin` on every `mix compile`, so no manual `cp` is needed.

---

## Bug 11 — `--native` deploy dies with `permission denied` on Elixir beams

**What happened**: native rebuilds aborted with:
```
** (File.CopyError) could not copy from
  .../platforms/coach_spike/build/dev/erlang/elixir/ebin/Elixir.Access.beam
  to ~/.mob/cache/otp-ios-device-<hash>/coach_spike/Elixir.Access.beam:
  permission denied
```

Two project-side mistakes combined here; neither is a mob bug on its own.

1. `_build/dev/lib/{elixir,eex,logger,mix}` held hand-copied duplicates of the
   OTP applications. `mob_dev` stages everything from `_build/dev/lib/*/ebin/*`
   into the app dir, and `File.cp!` preserves the `0444` mode of those beams.
   A later step, `copy_eex_stdlib_to_app/3`, copies the same names again and
   cannot overwrite them.
2. The `:gleam` Mix compiler put *every* staged ebin on the code path, including
   the OTP symlinks, so `:code.lib_dir(:elixir)` resolved to
   `build/dev/erlang/elixir` instead of the Elixir install. `mob_dev` uses that
   value to locate the stdlib beams it stages — pointing it at `0444` files
   guaranteed the collision above.

**Fix**: the compiler task now exposes only Gleam packages (they never contain
`Elixir.*.beam`), and the stale duplicates were removed:

```sh
rm -rf _build/dev/lib/{elixir,eex,logger,mix} ~/.mob/cache/otp-ios-device-*/coach_spike
```

`mix mob.cache --clear` is unnecessary — it also drops the 200–400 MB OTP
runtime.

**Verify** (both must hold before a native build):
```sh
ls _build/dev/lib | grep -E '^(elixir|eex|logger|mix)$'   # → no output
elixir -e 'IO.puts(:code.lib_dir(:elixir))'               # → /opt/homebrew/... or asdf path
```

Upstream still lacks the `chmod_writable/1` guard that `sync_otp_runtime_sim/1`
uses in the same file, so a staging dir left behind by a failed run must be
deleted too.

---

## Bug 12 — Tap a course → app exits, `beam_stdout.log` has no error at all

**What happened**: after the single-screen redesign, tapping a course card on
the Courses screen killed the app immediately. `xcrun devicectl device copy from`
pulled a `beam_stdout.log` containing only the relaunch banner — no KeyError,
no crash loop, nothing on the Elixir side.

**Root cause**: a prop shape the renderer does not support.

```elixir
# WRONG — a map, never valid for padding
padding: %{top: :space_xs, bottom: :space_xs, left: :space_sm, right: :space_sm}
```

`deps/mob/guides/components.md` documents `padding` as **number / token only**;
per-side padding is four separate props (`padding_top/right/bottom/left`).
`Mob.Renderer.resolve_token/3` only resolves atoms and numbers, so the map
survives into the JSON tree as an object, and `ios/mob_nif.m` then runs
`node.padding = [padding doubleValue]` on an `NSDictionary` →
unrecognized selector `-[__NSDictionaryI doubleValue]` → the process dies
before the BEAM can log anything.

**An empty error log is itself evidence**: a BEAM-side failure always writes a
trace to `beam_stdout.log`. A crash that leaves the log clean died in the NIF
or in Swift.

**Second defect in the same widget**: `corner_radius: :space_xs` — a *spacing*
token where only radius tokens (`:radius_sm/md/lg/pill`) resolve. Unknown
tokens pass through unresolved and reach iOS as a string, so the chip rendered
square instead of rounded. Same class of error as `border: true`, which is not
a Mob prop at all (it is `border_color` + `border_width`).

**Why tests missed it**: the padding audit test explicitly accepted maps,
justified by a doc claim that does not exist. Invented documentation is worse
than no test.

**Fix** (commit `617fe08`):

```elixir
padding: :space_sm
corner_radius: :radius_sm
border_color: :border, border_width: 1
```

**Regression tests** (`test/coach_screen_live_test.exs`): the spacing audit now
rejects maps outright, and a new radius audit rejects any `corner_radius` that
is not a number or a `:radius_*` token. Both were verified RED against `712eb0c`
and GREEN against `617fe08`.

**Verify**:

```sh
cd platforms/coach_spike && mix test --no-start test/coach_screen_live_test.exs
```

---

## Architecture lessons — beyond individual bugs

### 1. The dual-language (Gleam + Elixir) path works

We started skeptical — "is it worth the Elixir shim layer?" After seeing the full coaching loop (three phrases, three scores, lesson complete) run unchanged from plushie desktop to mob iOS, the answer is **yes**. The Gleam domain stayed 100% untouched. The Elixir adapter was ~280 lines.

### 2. Mob.Screen's message protocol needs defensive handle_info clauses

Mob sends many message types to screens: `{:permission, ...}`, `{:speech, ...}`, `{:tap, ...}`, plus internal mob messages. If your screen doesn't handle any single one → FunctionClauseError → crash loop. This is different from LiveView where unknown messages fall through gracefully.

**Recommendation**: Add a catch-all `def handle_info(_, s), do: {:noreply, s}` to every Mob.Screen you write.

### 3. `use Mob.Screen` generates a GenServer, not a LiveView process

The screen process IS a `:gen_server`. Tap events come as `handle_info({:tap, :tag}, socket)`, not as `handle_event`. This affects how you think about state management — it's pure OTP, no LiveView callbacks.

### 4. `ERL_LIBS` was the Gleam→Elixir bridge — superseded

Back then every `mix` command needed `ERL_LIBS=build/dev/erlang`, and forgetting
it produced `undef` errors at runtime. This is fixed structurally: the `:gleam`
compiler task in `platforms/coach_spike/mix.exs` runs `gleam build`, adds the
Gleam ebins to the code path, and mirrors the beams into `_build/<env>/lib`, so
plain `mix compile` and `mix deploy` work. The only remaining per-machine prefix
is `ERL_LIBS` for **bare `erl`/`elixir` one-off scripts** outside Mix.

### 5. Debugging BEAM-on-iOS requires pulling logs, not `mix mob.connect`

`mix mob.connect` needs `dist_cookies` which the sandbox blocks. Instead:
```sh
xcrun devicectl device copy from --device <UDID> \
  --source Documents --domain-type appDataContainer \
  --domain-identifier <bundle_id> --destination /tmp/coach_logs
cat /tmp/coach_logs/beam_stdout.log | tail -50
```

BEAM redirects stdout/stderr to `Documents/beam_stdout.log` (and beam_stderr.log) inside the app container. Pull those, read them, diagnose instantly.

### 6. The `.erl` bootstrap is mob's pattern, not a hack

The scaffold generates `src/<app_name>.erl` which:
1. Starts `compiler`, `elixir`, `logger` OTP apps
2. Verifies `mob_nif:platform()` loads
3. Calls `'Elixir.<AppModule>.App':start()`
4. Sleeps forever

This is Erlang, but it's **scaffold-generated** Erlang, not handwritten Erlang. The Erlang compiler is a first-class citizen on BEAM alongside Gleam and Elixir. Rewriting it in Gleam is a TODO (Gleam can emit lowercase-named modules from filenames), but it's not urgent — it's 15 lines and stable.

---

## Deployment recipe — copy-paste

```sh
# Everything happens in the checked-in mobile package — no /tmp, no copying:
cd platforms/coach_spike

# Compile (the :gleam compiler builds the domain core via its path dependency):
mix compile

# First time / after Info.plist change:
mix deploy --native --ios --device <UDID>

# Subsequent (seconds):
mix deploy --ios --device <UDID>

# Pull logs:
xcrun devicectl device copy from --device <UDID> \
  --source Documents --domain-type appDataContainer \
  --domain-identifier com.ex.coach --destination /tmp/coach_logs 2>/dev/null
cat /tmp/coach_logs/beam_stdout.log | tail -50
```
