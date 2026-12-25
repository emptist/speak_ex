defmodule SpeakEx.Material.Loader do
  @moduledoc """
  Parse raw transcript `.txt` files from `priv/assets/transcripts/` into
  `%SpeakEx.Course.Dialogue{}` and `%SpeakEx.Course.Lesson{}` structs.

  ## READS

  - `priv/assets/transcripts/{ID}.txt` — one dialogue per file
  - `priv/assets/split/{ID}/manifest.etf` — turn-to-audio mapping (R2)

  ## WRITES

  Pure parsing — no side effects. The caller decides where to persist.

  ## Transcript format (from GAS0001.txt)

      D: What brings you in today?

      P: I've just been feeling like very nauseated...

      D: When did this start?

  Lines starting with `D:` are doctor turns; `P:` are patient turns.
  Blank lines separate turns. Anything else (headers, footers) is ignored.

  ## Category derivation

  The file stem prefix maps to a `:category` atom:

      GAS → :gas   CAR → :car   RES → :res
      MSK → :msk   DER → :der   GEN → :gen

  Files without a known prefix get `:text`.
  """

  alias SpeakEx.Course.{Dialogue, Lesson, Phrase, Turn}

  @category_map %{
    "GAS" => :gas,
    "CAR" => :car,
    "RES" => :res,
    "MSK" => :msk,
    "DER" => :der,
    "GEN" => :gen
  }

  @doc "Parse a transcript file at `path` into a `%Dialogue{}`."
  @spec parse_dialogue(String.t()) :: {:ok, Dialogue.t()} | {:error, term()}
  def parse_dialogue(path) when is_binary(path) do
    case File.read(path) do
      {:ok, content} ->
        id = Path.basename(path, ".txt")
        category = category_from_id(id)
        turns = parse_turns(content)

        {:ok, %Dialogue{
          id: id,
          category: category,
          turns: turns,
          audio_source: split_audio_path(id)
        }}

      {:error, reason} ->
        {:error, {:read_failed, reason}}
    end
  end

  @doc "Build a `%Lesson{}` from a parsed `%Dialogue{}` — keeps only worthy turns."
  @spec to_lesson(Dialogue.t()) :: Lesson.t()
  def to_lesson(%Dialogue{id: id, audio_source: audio_source, turns: turns}) do
    phrases =
      turns
      |> Enum.filter(& &1.worthy?)
      |> Enum.map(fn turn ->
        %Phrase{
          index: turn.index,
          role: turn.role,
          text: turn.text,
          audio_source: audio_source
        }
      end)

    %Lesson{
      id: id,
      title: lesson_title(id, turns),
      phrases: phrases,
      audio_source: audio_source,
      total_turns: length(turns)
    }
  end

  @doc "List all available transcript IDs (file stems) from `priv/assets/transcripts/`."
  @spec list_transcript_ids() :: [String.t()]
  def list_transcript_ids do
    transcripts_dir()
    |> Path.join("*.txt")
    |> Path.wildcard()
    |> Enum.map(fn path -> Path.basename(path, ".txt") end)
    |> Enum.sort()
  end

  # ── Internal ──────────────────────────────────────────────────────────────

  defp parse_turns(content) do
    content
    |> String.split("\n")
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
    |> Enum.with_index(1)
    |> Enum.reduce([], fn {line, idx}, acc ->
      case parse_line(line) do
        {:ok, role, text} ->
          worthy = word_count(text) >= 3
          turn = %Turn{index: idx, role: role, text: text, worthy?: worthy}
          acc ++ [turn]

        :skip ->
          acc
      end
    end)
  end

  defp parse_line("D: " <> rest), do: {:ok, :doctor, String.trim(rest)}
  defp parse_line("P: " <> rest), do: {:ok, :patient, String.trim(rest)}
  defp parse_line(_), do: :skip

  defp word_count(text) do
    text
    |> String.split(~r/\s+/, trim: true)
    |> length()
  end

  defp category_from_id(id) do
    prefix = String.upcase(String.slice(id, 0..2))

    Map.get(@category_map, prefix, :text)
  end

  defp lesson_title(id, [first_turn | _rest]) do
    # Use first patient turn as a rough topic hint; fall back to ID
    topic =
      first_turn.text
      |> String.split(~r/[.!?]/)
      |> List.first()
      |> String.trim()
      |> String.slice(0, 50)

    "#{id}: #{topic}"
  end

  defp lesson_title(id, []), do: id

  defp split_audio_path(id) do
    Path.join([:code.priv_dir(:speak_ex), "assets", "split", id])
  end

  defp transcripts_dir do
    Path.join([:code.priv_dir(:speak_ex), "assets", "transcripts"])
  end
end
