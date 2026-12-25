defmodule SpeakEx.Material.LoaderTest do
  use ExUnit.Case, async: true

  alias SpeakEx.Material.Loader
  alias SpeakEx.Course.{Dialogue, Lesson}

  # ── parse_dialogue ────────────────────────────────────────────────────────

  test "parse_dialogue/1 reads GAS0001.txt and returns valid dialogue" do
    path = Path.join([:code.priv_dir(:speak_ex), "assets", "transcripts", "GAS0001.txt"])

    assert {:ok, %Dialogue{} = d} = Loader.parse_dialogue(path)
    assert d.id == "GAS0001"
    assert d.category == :gas
    assert length(d.turns) > 0
    assert d.audio_source =~ "split/GAS0001"
  end

  test "parse_dialogue/1 returns error for missing file" do
    assert {:error, {:read_failed, _}} = Loader.parse_dialogue("/nonexistent/NOPE.txt")
  end

  test "parse_dialogue/1 correctly identifies doctor and patient roles" do
    path = Path.join([:code.priv_dir(:speak_ex), "assets", "transcripts", "GAS0001.txt"])
    {:ok, %Dialogue{turns: turns}} = Loader.parse_dialogue(path)

    roles = Enum.map(turns, & &1.role)
    assert :doctor in roles
    assert :patient in roles
  end

  test "parse_dialogue/1 marks short turns as unworthy" do
    path = Path.join([:code.priv_dir(:speak_ex), "assets", "transcripts", "GAS0001.txt"])
    {:ok, %Dialogue{turns: turns}} = Loader.parse_dialogue(path)

    short = Enum.filter(turns, &(&1.worthy? == false))
    # There should be some short turns (e.g. "Yeah.", "OK.")
    assert length(short) > 0
  end

  # ── to_lesson ────────────────────────────────────────────────────────────

  test "to_lesson/1 keeps only worthy turns as phrases" do
    path = Path.join([:code.priv_dir(:speak_ex), "assets", "transcripts", "GAS0001.txt"])
    {:ok, dialogue} = Loader.parse_dialogue(path)
    lesson = Loader.to_lesson(dialogue)

    assert %Lesson{} = lesson
    assert lesson.id == "GAS0001"
    assert lesson.total_turns == length(dialogue.turns)
    assert length(lesson.phrases) <= length(dialogue.turns)

    # Every phrase should be worthy (word count >= 3)
    assert Enum.all?(lesson.phrases, fn p ->
      p.text |> String.split(~r/\s+/) |> length() >= 3
    end)
  end

  test "to_lesson/1 phrases carry audio_source" do
    path = Path.join([:code.priv_dir(:speak_ex), "assets", "transcripts", "GAS0001.txt"])
    {:ok, dialogue} = Loader.parse_dialogue(path)
    lesson = Loader.to_lesson(dialogue)

    assert Enum.all?(lesson.phrases, &(&1.audio_source == dialogue.audio_source))
  end

  # ── list_transcript_ids ───────────────────────────────────────────────────

  test "list_transcript_ids/0 returns sorted IDs from priv/assets/transcripts/" do
    ids = Loader.list_transcript_ids()

    assert is_list(ids)
    assert "GAS0001" in ids
    assert Enum.sort(ids) == ids
  end

  test "list_transcript_ids/0 returns at least 200 transcripts" do
    # We hard-linked 272 transcripts from speak_engl
    assert length(Loader.list_transcript_ids()) >= 200
  end

  # ── category_from_id (via parse_dialogue) ─────────────────────────────────

  test "category derivation works for all prefixes" do
    # Test by parsing one of each category if available
    ids = Loader.list_transcript_ids()
    categories =
      ids
      |> Enum.map(fn id ->
        path = Path.join([:code.priv_dir(:speak_ex), "assets", "transcripts", "#{id}.txt"])
        {:ok, d} = Loader.parse_dialogue(path)
        {id, d.category}
      end)
      |> Enum.group_by(fn {_id, cat} -> cat end, fn {id, _cat} -> id end)

    assert Map.has_key?(categories, :gas)
    assert Map.has_key?(categories, :car) or Map.has_key?(categories, :res)
  end
end
