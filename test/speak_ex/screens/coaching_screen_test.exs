defmodule SpeakEx.Screens.CoachingScreenTest do
  use ExUnit.Case, async: true

  alias SpeakEx.Screens.CoachingScreen

  # ── Manifest decoding (pure Elixir, no Mob NIF needed) ────────────────────

  test "manifest.etf decodes into structured turns" do
    path = Path.join([:code.priv_dir(:speak_ex), "assets", "split", "RES0203", "manifest.etf"])
    {:ok, data} = File.read(path)
    {:manifest, id, _mp3, _txt, duration, raw_turns} = :erlang.binary_to_term(data)

    assert id == "RES0203"
    assert duration > 0
    assert length(raw_turns) > 0

    # Decode first turn
    first = CoachingScreen.decode_turn(hd(raw_turns))
    assert %{index: 0} = first
    assert first.role in [:doctor, :patient]
    assert is_binary(first.text)
    assert first.words > 0
    assert is_binary(first.audio_file)
    assert String.starts_with?(first.audio_file, "turn_")
  end

  test "manifest turns have sequential indices" do
    path = Path.join([:code.priv_dir(:speak_ex), "assets", "split", "RES0203", "manifest.etf"])
    {:ok, data} = File.read(path)
    {:manifest, _id, _, _, _, raw_turns} = :erlang.binary_to_term(data)

    indices = Enum.map(raw_turns, fn {:manifest_turn, idx, _, _, _, _, _, _, _} -> idx end)
    assert indices == Enum.sort(indices)
    assert hd(indices) == 0
  end

  test "missing manifest gracefully returns empty turns" do
    # A lesson without split/ dir
    result = CoachingScreen.load_manifest("GAS0001")
    assert %{lesson_id: "GAS0001"} = result
    # GAS0001 split dir may or may not have manifest; either way it returns a map
    assert is_list(result.turns)
  end

  test "turn_audio_path/2 builds correct priv path" do
    path = CoachingScreen.turn_audio_path("RES0203", "turn_0000.mp3")
    assert path =~ "split/RES0203/turn_0000.mp3"
  end

  test "turn_audio_path/2 file actually exists on disk" do
    path = CoachingScreen.turn_audio_path("RES0203", "turn_0000.mp3")
    assert File.exists?(path), "expected audio file at #{path}"
  end
end
