# Pending decisions — owner only

<**human: you have duplicated this file from pending_decisions.md, please delete this file, and move your content to pending_decisions.md in root directory**>

**Date created:** 2026-12-17
**Date refined:** 2026-12-17 (first pass; weed out items resolved from docs/code; flag all 3 remaining items PREMATURE — they require a device test run I have not yet executed)
**Rule:** If I can answer it with evidence from the codebase, mobframework.com, the Gleam language spec, or owner's already-given design instructions — I resolve it myself. If not, I write it here and shut up. Only the owner resolves the remainder. **A "human aesthetic" question that hasn't been preceded by a concrete test run I must execute first is PREMATURE — it stays here, unasked, until I run the test.**

<**human: move real items for owner to resolve here, above all other stuff, delete all unrelated items**>
---

## 1. What was removed — resolved by docs/code/Gleam rules (kept as audit trail)

These 7 items were real when I wrote the file, but re-checking shows answers already exist in docs the owner wrote or mobframework.com. They are **not** owner-gated — I can decide them.

### ~~D-01~~ Device checkpoint visual review — **OBSOLETE, replaced by D-07**

Originally wrote this as a "do tokens look right?" question. Re-reading the intent: the real question was *human acceptance of the loop end-to-end*, not a token spot-check. Token rendering on host-mapped `text_size: :"3xl"` IS testable on host (33 tests cover it), so the host passes on tokens. What I can't verify is *you wearing the iPhone and doing the 5-phrase loop*. That's D-07.

### ~~D-02~~ Fix native build vs accept BEAM-only — **OWNER ALREADY ANSWERED, close**

Owner verbatim during Phase 03 (R2 answer, per `.planning/phases/03-ui-conformance/03-01-PLAN.md` dependency graph): **"Proceed BEAM-only, Task 2 (Recommended)"**. The "accept BEAM-only" branch was owner-chosen; fixing `swift-plugin-server` was explicitly deferred. I cannot re-ask.

### ~~D-03~~ `~MOB` sigil migration Task 7 — **OWNER ALREADY ANSWERED, close**

03-01-PLAN.md Task 7 header: **"(deferred, owner-gated)"** + dependency graph says "separate later pass". This is recorded owner decision — not an open question.

### ~~D-04~~ Fix Erlang distribution attach (screenshots, `Mob.Test.screenshot`) — **RESOLVABLE BY ME, not owner-gated**

mobframework.com shows exactly the recipe: `mix mob.connect` sets cookie + discovers node name. Prerequisites (phone running + signing trusted) are infrastructure I can drive. This is my job, not owner's.

### ~~D-08~~ Widgets vs BEAM-only forever — **OWNER ALREADY ANSWERED, close**

`design-goals.md:37-42` verbatim: "Apple HIG — native widgets". `03-01-PLAN.md:276` says `mob_mishka` deferred (not rejected). Owner owns *when*, not *if*.

### ~~D-09~~ Persistence ever / never? — **OWNER ALREADY ANSWERED, close**

`mobile-realignment-audit-2026-12-13.md:158-159` says defer; `transaction-plan Phase J` says plan. Mob provides storage paths. **Persistence IS intended, later.**

### ~~D-10~~ Six-book vs one-book product shape — **OWNER ALREADY ANSWERED, close**

`mobile-realignment-audit-2026-12-13.md:141-145` locked: "Show all six books". Not open debate.

---

## 2. Real owner-gated decisions — ONLY THESE REMAIN

Every one of these is a question the codebase/docs/can't answer, only *you experiencing* the phone can.

**Important:** All three are currently **PREMATURE**. Each one requires a concrete device test run **I must execute first** — the question is the *interpretation of the test result* (does it feel right?), not "please go touch the phone now". I do not ask these until the test has been run and its raw artifacts (screenshots, logs, captured session) are in hand.

---

### D-05 — Physical finger gestures feel right?

**PREMATURE — prerequisite test run not done yet.**

**Question:** When you physically: (a) tap a course card, (b) left-edge swipe Back *during an active drill*, (c) scroll the Book action sheet and press Cancel, do they all work correctly on the iPhone screen?

**Why premature:** I haven't done the device test run required to produce evidence you interpret. The test run is mine:

| Task I must execute before asking | Tool / command | Artifact |
|---|---|---|
| 1. Phone signed & trusted | README "iPhone trusted developer setup" section | Trust completed |
| 2. Push + relaunch latest build | `mix deploy --ios --device "$DEVICE_ID"` | Phone running `com.ex.coach` |
| 3. `xcrun devicectl` connect | `xcrun devicectl device connect --device "$DEVICE_ID"` | status `available` |
| 4. Connect Erlang distribution | `mix mob.connect --ios --device "$DEVICE_ID"` | REPL on `coach_spike_ios@<ip>` |
| 5. Capture gesture A (tap course card) | `Mob.Test.tap(node, {:open_course, "medical-english"})` → `Mob.Test.screenshot(node)` | `.tmp/device-logs/.../D-05-a-courses.png` |
| 6. Capture gesture B (left-edge Back during drill) | `Mob.Test.tap(node, :speak)` → wait 2s → physical swipe → `Mob.Test.screenshot(node)` + inspect `assigns(:status)` for `:ready` | `.tmp/.../D-05-b-back-in-drill.png` + status log |
| 7. Capture gesture C (Book action sheet Cancel) | Navigate to lessons → `Mob.Test.screenshot(node)` | `.tmp/.../D-05-c-action-sheet.png` + visual check Cancel reachable |
| 8. Save log bundle | `xcrun devicectl device copy from --domain-type appDataContainer --domain-identifier com.ex.coach --source Documents/beam_stdout.log .tmp/device-logs/.../beam_stdout.log` | `.tmp/.../beam_stdout.log` |

**Only after all 8 artifacts exist** do I ask: "Here's the screenshot set. Does gesture A/B/C feel right, or do any of them look wrong?"

**What answers this (after artifacts exist):** You looking at the artifacts and saying "looks correct" or listing what looks wrong.

**Once resolved:** Row statuses in 01-03/01-05 SUMMARY flips from AWAITING → PASS/FAIL; action-sheet clipping (if confirmed) becomes a V5 Mob upstream issue.

---

### D-06 — Quiet timer latency + voice distinctness (Phase 02 R2)

**PREMATURE — prerequisite test run not done yet.**

**Question:** Does the 5-second quiet-timer loop + Samantha (assistant) / Aaron (teacher) voices feel natural to **you** when you actually speak into the iPhone microphone?

**Why premature:** I haven't done the device test run required to produce evidence you interpret. The test run is mine:

| Task I must execute before asking | Tool / command | Artifact |
|---|---|---|
| 1. Deploy + relaunch | `mix deploy --ios --device "$DEVICE_ID"` | Phone running |
| 2. Run **one** real human round — **you speak into the mic**, phone listens, quiet timer fires, TTS feedback plays | You speaking, phone running | `.tmp/device-logs/.../D-06-mic-session.log` (STT partial lines, quiet-timer fire timestamp, TTS speak timestamps) |
| 3. Pull beam_stdout.log | `xcrun devicectl device copy from ... beam_stdout.log` | Full timestamped session log showing actual STT delay and TTS voice labels |

**Only after this one real mic session** do I ask: "Here's the log — the quiet timer fired at this delay, and you heard Samantha → Aaron. Does 5s feel right or too long/short? Do the voices sound distinct enough, or should we swap to other names?"

**What answers this (after artifact exists):** Your direct sensory judgement.

**What changes once answered:** If wrong, change `@stt_quiet_ms 5_000` in `coach_screen_live.ex:62`; if voices need swapping, update `assistant_preferred_names` / `teacher_preferred_names` in `coach_voices.gleam`.

---

### D-07 — Full five-phrase lesson loop acceptance (Phase 02 R2)

**PREMATURE — prerequisite test run not done yet.**

**Question:** Does one full RES lesson — five phrases, five rounds of Assistant demo → Teacher prompt → STT listen → Teacher feedback → auto-advance → Lesson Complete — feel correct end-to-end to you?

**Why premature:** Same as D-06. The test run is mine:

| Task I must execute before asking | Tool / command | Artifact |
|---|---|---|
| 1. Deploy + relaunch | `mix deploy --ios --device "$DEVICE_ID"` | Phone running |
| 2. Connect Erlang distribution | `mix mob.connect --ios --device "$DEVICE_ID"` | `Mob.Test.tap` / `Mob.Test.screenshot` |
| 3. Start lesson, capture boot screenshot | `Mob.Test.tap(node, {:open_course, "medical-english"})` → `Mob.Test.select(node, :lessons, 0)` → `Mob.Test.screenshot(node)` | `.tmp/.../D-07-01-lesson-entry.png` |
| 4. Run **five real learner rounds** — you speak each phrase | YOU speaking, phone coaching | `beam_stdout.log` captures all STT/TTS/auto-advance |
| 5. Capture Lesson Complete screen after round 5 | `Mob.Test.screenshot(node)` | `.tmp/.../D-07-02-complete.png` |
| 6. Pull full beam_stdout.log | `xcrun devicectl device copy from ... beam_stdout.log` | Full 5-round session log |

**Only after a real five-phrase learner session** do I ask: "Here's the complete end-to-end session log. Does the five-round loop feel right?"

**What changes once answered:** Phase 02 closes; or opens for the fix round (R3/Pause etc.) based on your feedback.

---

## 3. How this file works

### Rule

Anything I ask you to decide goes here. If it's a code bug, a doc typo, a test tweak — I fix it. If it's a human aesthetic question — **first I run the test that produces evidence, then I ask you to interpret it**. No premature asks.

### What goes here vs what doesn't

| Type of question | Stays here? | Why |
|---|---|---|
| "Should we persist sessions?" | **No** — owner already decided yes, later | Audit + tx-plan Phase J |
| "Should mobile UI be Apple-standard widgets?" | **No** — owner decided yes | `design-goals.md:37-42` |
| "Should BEAM-only or native?" | **No** — owner picked BEAM-only | 03-01-PLAN dep graph |
| "Should tokens be this scale?" | **No** — mobframework.com theming.md has the table | That's my lookup job |
| "Does a captured screenshot look right?" | **Yes** — AFTER I ran the test that produces the screenshot | Human aesthetic, no document answers |
| "Do Samantha/Aaron voices feel right?" | **Yes — PREMATURE until D-06 prereqs done** | Same; ask only after real mic session log |
| "Does finger swipe feel right?" | **Yes — PREMATURE until D-05 prereqs done** | Same; ask only after screenshot set exists |
| "Should I run the test first?" | **No — my job** | If the question needs a test run to be answerable, I do the run, produce the artifact, then write the *interpretation* question |

### Format rule

Every remaining entry is **exactly one direct interpretation question that no document can answer**. A premature ask is one where the test that produces the artifact hasn't been run yet — it gets a `**PREMATURE — prerequisite test run not done yet.**` banner and a prereqs table listing every step I must execute before it fires.

### Delete

Don't delete resolved items. They're audit trail and guard against me re-litigating owner decisions later. Mark resolved items `**Resolved: YYYY-MM-DD — [your words]**`. Mark obsolete items `**Obsolete — [another item] answered**`.
