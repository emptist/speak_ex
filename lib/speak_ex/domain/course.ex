defmodule SpeakEx.Course do
  @moduledoc """
  Pure domain structs for course → dialogue → turn → phrase hierarchy.

  ## READS / WRITES

  Pure data — no IO, no Mob, no Ecto. Values are built by material loaders
  (future R1) and consumed by coach controller (R2) and UI screens.

  ## Hierarchy (from MATERIALS_DESIGN_2026-11-15.md)

      Course (e.g. "GAS — Gastrointestinal", 42 lessons)
        └─ Lesson (one dialogue flattened to practice-worthy Phrases)
             └─ Phrase (one worthy turn, both D and P roles)

  A Dialogue is one raw transcript (.txt) with D:/P: tagged turns. A Lesson
  is a Dialogue filtered to only worthy turns and flattened to Phrase[].

  ## Why one module for all structs

  All five structs (Course, Dialogue, Turn, Lesson, Phrase) form one
  connected graph — splitting them across modules creates import churn and
  makes the type graph hard to read. Keeping them together means the loader
  and consumer both import one module and see all shapes at once.

  ## No `new/1` birth functions

  Per dltdd rule (adapted from gleam R49): values are constructed where
  they are owned. A birth function that cannot say *which* birth it is —
  Course from assets? from JSON? a demo course? — says nothing useful and
  invites factory inventories. Callers build structs directly with
  `%Course{...}` or `struct(Course, fields)` at the site that knows the
  source.
  """

  # ── Category ──────────────────────────────────────────────────────────────

  @typedoc """
  Six clinical category prefixes from the 272-dialogue asset set.
  Text-only demo courses (greetings, introductions) sit under no category
  and use `:text`.
  """
  @type category() :: :gas | :car | :res | :msk | :der | :gen | :text

  # ── Course ────────────────────────────────────────────────────────────────

  defmodule Course do
    @moduledoc """
    One course — a named collection of lessons/dialogues under a category.

    Fields:
    - `:id` — the category prefix (e.g. `"GAS"`), or `"text"` for text courses
    - `:title` — display title (e.g. `"Gastrointestinal"`)
    - `:category` — one of the six clinical categories or `:text`
    - `:lessons` — the lesson list (flattened dialogues)
    - `:dialogues` — the raw dialogues, kept alongside for turn-by-turn access

    A course knows BOTH its lessons (for the coach) and its raw dialogues
    (for future v2 turn-by-turn audio). The loader builds both; consumers
    pick what they need.
    """
    defstruct [:id, :title, :category, lessons: [], dialogues: []]

    @type t :: %__MODULE__{
            id: String.t(),
            title: String.t(),
            category: SpeakEx.Course.category(),
            lessons: [SpeakEx.Course.Lesson.t()],
            dialogues: [SpeakEx.Course.Dialogue.t()]
          }
  end

  # ── Dialogue ──────────────────────────────────────────────────────────────

  defmodule Dialogue do
    @moduledoc """
    One raw transcript (.txt) — 30–80 paired D:/P: turns with a matching
    .mp3 audio source. The bridge between raw materials and a Lesson.

    Fields:
    - `:id` — the file stem (e.g. `"GAS0001"`)
    - `:category` — derived from the stem prefix
    - `:turns` — parsed D:/P: tagged turns (all, worthy and not)
    - `:audio_source` — path to the matching .mp3
    """
    defstruct [:id, :category, :turns, :audio_source]

    @type t :: %__MODULE__{
            id: String.t(),
            category: SpeakEx.Course.category(),
            turns: [SpeakEx.Course.Turn.t()],
            audio_source: String.t()
          }
  end

  # ── Turn ──────────────────────────────────────────────────────────────────

  defmodule Turn do
    @moduledoc """
    One turn in a dialogue — a D: or P: line with its role and word count.

    Fields:
    - `:index` — 1-based position in the dialogue
    - `:role` — `:doctor` or `:patient`
    - `:text` — the raw line text (no D:/P: prefix, trimmed)
    - `:worthy?` — `true` if word count ≥ 3, i.e. practice-worthy
    """
    defstruct [:index, :role, :text, worthy?: false]

    @type role() :: :doctor | :patient

    @type t :: %__MODULE__{
            index: pos_integer(),
            role: role(),
            text: String.t(),
            worthy?: boolean()
          }
  end

  # ── Lesson ────────────────────────────────────────────────────────────────

  defmodule Lesson do
    @moduledoc """
    One dialogue flattened to practice-worthy Phrases. What the coach
    controller consumes — it doesn't know about Dialogues or Turns.

    Every phrase in a dialogue-based lesson carries the **same** audio
    source (the whole .mp3). The platform plays it once; each phrase index
    tells the coach where in the sequence we are, but the audio doesn't
    change between phrases.

    Fields:
    - `:id` — same as the source dialogue stem (e.g. `"GAS0001"`)
    - `:title` — display title (e.g. `"Nausea and vomiting"`)
    - `:phrases` — worthy turns only, one Phrase per worthy Turn
    - `:audio_source` — path to the whole .mp3 (carried on every phrase too)
    - `:total_turns` — count of ALL turns in the source dialogue (for UI display)
    """
    defstruct [:id, :title, :phrases, :audio_source, total_turns: 0]

    @type t :: %__MODULE__{
            id: String.t(),
            title: String.t(),
            phrases: [SpeakEx.Course.Phrase.t()],
            audio_source: String.t(),
            total_turns: non_neg_integer()
          }
  end

  # ── Phrase ────────────────────────────────────────────────────────────────

  defmodule Phrase do
    @moduledoc """
    One practice-worthy turn — what the learner listens to, repeats, and
    gets scored against. The smallest unit the coach engine handles.

    Fields:
    - `:index` — carries the Turn's 1-based index (sequence position in dialogue)
    - `:role` — `:doctor` or `:patient`
    - `:text` — the practice text (no D:/P: prefix)
    - `:audio_source` — path to the .mp3 the whole dialogue plays from
    """
    defstruct [:index, :role, :text, :audio_source]

    @type t :: %__MODULE__{
            index: pos_integer(),
            role: SpeakEx.Course.Turn.role(),
            text: String.t(),
            audio_source: String.t()
          }
  end
end
