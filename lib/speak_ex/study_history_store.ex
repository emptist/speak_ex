defmodule SpeakEx.StudyHistoryStore do
  @moduledoc """
  Wire-up between `SpeakEx.StudyHistory` (pure domain) and `SpeakEx.EtfStore`
  (append-only ETF frames). This module owns the **file path** and the
  **serialisation boundary**.

  ## READS

  - The study history trail file at the platform data directory
  - `SpeakEx.StudyHistory.resume_lesson/2` / `resume_point/1` (pure)

  ## WRITES

  - `SpeakEx.EtfStore.save/2` — append one ETF frame per update
  - The whole trail is re-serialised as one term per frame (newest snapshot wins)

  ## File location

  iOS: `Mob.Device.data_dir()/study_history.etf`
  Android: same via Mob's platform-aware data dir
  Host (tests): `System.tmp_dir!()/study_history_test.etf`
  """

  alias SpeakEx.{EtfStore, StudyHistory}
  alias SpeakEx.StudyHistory.Event

  @doc "The path to the study history trail file."
  @spec path() :: String.t()
  def path do
    dir =
      case function_exported?(Mob, :data_dir, 0) do
        true -> Mob.data_dir()
        false -> System.tmp_dir!()
      end

    Path.join(dir, "study_history.etf")
  end

  @doc "Load the current trail (newest-first). Returns `[]` on first launch."
  @spec load() :: [Event.t()]
  def load do
    p = path()

    case EtfStore.load(p) do
      {:ok, []} ->
        StudyHistory.empty()

      {:ok, frames} ->
        case EtfStore.newest_snapshot(frames) do
          {:ok, trail} when is_list(trail) -> trail
          _ -> StudyHistory.empty()
        end

      {:error, _} ->
        StudyHistory.empty()
    end
  end

  @doc "Record `opened_book` and persist. Returns the updated trail."
  @spec record_opened_book(String.t()) :: [Event.t()]
  def record_opened_book(book_id) do
    trail = load() |> StudyHistory.append_opened_book(book_id, now())
    persist(trail)
    trail
  end

  @doc "Record `studied_lesson` (or `completed_lesson`) and persist."
  @spec record_studied_lesson(String.t(), String.t(), boolean()) :: [Event.t()]
  def record_studied_lesson(book_id, lesson_id, completed \\ false) do
    trail = load() |> StudyHistory.append_studied_lesson(book_id, lesson_id, now(), completed)
    persist(trail)
    trail
  end

  @doc "Resume point `{book_id, lesson_id}` or `nil`."
  @spec resume_point() :: {String.t(), String.t()} | nil
  def resume_point, do: StudyHistory.resume_point(load())

  @doc "Resume lesson for a given book, or `nil`."
  @spec resume_lesson(String.t()) :: String.t() | nil
  def resume_lesson(book_id), do: StudyHistory.resume_lesson(load(), book_id)

  # ── Internal ──────────────────────────────────────────────────────────────

  defp persist(trail) do
    binary = :erlang.term_to_binary(trail)
    EtfStore.save(path(), binary)
  end

  defp now, do: System.system_time(:second)
end
