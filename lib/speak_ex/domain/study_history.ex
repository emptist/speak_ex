defmodule SpeakEx.StudyHistory do
  @moduledoc """
  The "暗线" (hidden trail) — append-only record of what the learner opened
  and studied, used for resume-after-interrupt.

  ## READS

  Nothing — this is a pure data module. No file IO, no Mob, no Ecto.

  ## WRITES

  A new `%Event{}` prepended to the trail (newest-first).

  ## DESIGN RULES (from speak_engl study_history.gleam + owner 2026-12-18)

  Resume semantics:

  - **per book** — the lesson most recently studied *in that book*, whether
    it was opened or completed;
  - **globally** — the most recent study event anywhere;
  - a book with no study event yet has no resume point (caller falls back
    to its first lesson).

  ## Why a separate module

  Resume logic is a pure function that must stay separate from file IO.
  Keeping it pure lets unit tests exercise every edge case (empty history,
  book with only OpenedBook events, completed vs opened distinction)
  without touching disk. Serialisation lives in `SpeakEx.EtfStore`, not here.
  """

  # ── Types ─────────────────────────────────────────────────────────────────

  @typedoc "The learner opened a book, opened/studied/completed a lesson."
  @type action() :: :opened_book | :studied_lesson | :completed_lesson

  @typedoc """
  One event on the trail. Newest events are prepended, so the trail is
  stored newest-first. `lesson_id` is empty string for `:opened_book`.
  """
  @type event() :: %{
          __struct__: Event,
          action: action(),
          book_id: String.t(),
          lesson_id: String.t(),
          at: integer()
        }

  defmodule Event do
    @moduledoc "One study event on the history trail."
    defstruct [:action, :book_id, :lesson_id, :at]
    @type t :: %__MODULE__{
            action: SpeakEx.StudyHistory.action(),
            book_id: String.t(),
            lesson_id: String.t(),
            at: integer()
          }
  end

  # ── Public API ────────────────────────────────────────────────────────────

  @doc """
  An empty history trail. One caller site (first launch, no study yet)
  that doesn't want to call `append_opened_book` with bogus data.
  """
  @spec empty() :: [Event.t()]
  def empty(), do: []

  @doc """
  Record "learner opened a book" — no lesson is implied yet.

  Prepends a new Event at the head. `at` should be `System.system_time(:second)`
  or the app's clock source — callers supply it; this module owns no clock.
  """
  @spec append_opened_book([Event.t()], String.t(), integer()) :: [Event.t()]
  def append_opened_book(trail, book_id, at) do
    [%Event{action: :opened_book, book_id: book_id, lesson_id: "", at: at} | trail]
  end

  @doc """
  Record "learner studied a lesson" — either a fresh open or a completion.

  `completed: true` → `:completed_lesson`, `false` → `:studied_lesson`.
  Prepends to trail. Both forms are useful because resume logic reads the
  action to decide what counts as a valid resume point (`:opened_book` alone
  does NOT count — only lessons do).
  """
  @spec append_studied_lesson([Event.t()], String.t(), String.t(), integer(), boolean()) :: [Event.t()]
  def append_studied_lesson(trail, book_id, lesson_id, at, completed) do
    action = if completed, do: :completed_lesson, else: :studied_lesson

    [%Event{action: action, book_id: book_id, lesson_id: lesson_id, at: at} | trail]
  end

  @doc """
  The lesson the learner was last studying in this book, or `nil`.

  Walks newest-first, skips `:opened_book` events (they name no lesson),
  returns the first `:studied_lesson` or `:completed_lesson` whose
  `book_id` matches. An empty trail or a book with only `:opened_book`
  events returns `nil`.
  """
  @spec resume_lesson([Event.t()], String.t()) :: String.t() | nil
  def resume_lesson(trail, book_id) do
    Enum.find_value(trail, nil, fn
      %Event{action: :opened_book} -> nil
      %Event{book_id: ^book_id, lesson_id: ""} -> nil
      %Event{book_id: ^book_id, lesson_id: lesson_id} -> lesson_id
      _ -> nil
    end)
  end

  @doc """
  `{book_id, lesson_id}` of the most recent study event anywhere, or `nil`.

  Same scan as `resume_lesson` but no book_id filter — returns whichever
  book/lesson pair was last studied. Empty trail or only `:opened_book`
  events → `nil`.
  """
  @spec resume_point([Event.t()]) :: {String.t(), String.t()} | nil
  def resume_point(trail) do
    Enum.find_value(trail, nil, fn
      %Event{action: :opened_book} -> nil
      %Event{lesson_id: ""} -> nil
      %Event{book_id: book_id, lesson_id: lesson_id} -> {book_id, lesson_id}
    end)
  end

  @doc """
  The whole trail oldest-first — the chronological record.

  Useful for debug display or export. Consumers should use `resume_lesson`
  and `resume_point` for logic; this is for display.
  """
  @spec events([Event.t()]) :: [Event.t()]
  def events(trail), do: Enum.reverse(trail)
end
