defmodule SpeakEx.R0Test do
  @moduledoc """
  R0 domain module tests — SafeDecode, EtfStore, StudyHistory, Course structs.

  These tests hold the design contracts from speak_engl architecture docs
  and MATERIALS_DESIGN_2026-11-15.md. Each test asserts a specific behaviour
  that the production code must provide.

  SafeDecode: always, because it has zero file IO deps.
  EtfStore: use temp files for round-trip and torn-tail tests.
  StudyHistory: pure data — no temp files needed.
  Course structs: pure data — just construction and shape checks.
  """
  use ExUnit.Case, async: true

  # ── Course structs (pure data — testable now) ──────────────────────────────

  describe "Course structs" do
    alias SpeakEx.Course.{Course, Dialogue, Turn, Lesson, Phrase}

    test "Course builds with six clinical categories + :text" do
      course = %Course{
        id: "GAS",
        title: "Gastrointestinal",
        category: :gas,
        lessons: [],
        dialogues: []
      }

      assert course.category in [:gas, :car, :res, :msk, :der, :gen, :text]
    end

    test "Dialogue + Turn shape: D:/P: role and worthy flag" do
      dialogue = %Dialogue{
        id: "GAS0001",
        category: :gas,
        turns: [
          %Turn{index: 1, role: :doctor, text: "What brings you in today?", worthy?: true},
          %Turn{index: 2, role: :patient, text: "No.", worthy?: false}
        ],
        audio_source: "assets/audio/GAS0001.mp3"
      }

      assert length(dialogue.turns) == 2
      assert hd(dialogue.turns).role == :doctor
      assert Enum.any?(dialogue.turns, &(&1.worthy?))
    end

    test "Lesson flattens worthy turns to Phrases, all carry same audio_source" do
      lesson = %Lesson{
        id: "GAS0001",
        title: "Nausea and vomiting",
        phrases: [
          %Phrase{index: 1, role: :doctor, text: "What brings you in today?", audio_source: "GAS0001.mp3"},
          %Phrase{index: 3, role: :doctor, text: "When did this start?", audio_source: "GAS0001.mp3"}
        ],
        audio_source: "GAS0001.mp3",
        total_turns: 6
      }

      assert length(lesson.phrases) == 2
      assert Enum.all?(lesson.phrases, &(&1.audio_source == lesson.audio_source))
      assert lesson.total_turns == 6
    end

    test "Phrase and Turn role atoms are :doctor / :patient only" do
      for role <- [:doctor, :patient] do
        assert match?(%Turn{role: ^role}, %Turn{index: 1, role: role, text: "x"})
        assert match?(%Phrase{role: ^role}, %Phrase{index: 1, role: role, text: "x", audio_source: ""})
      end
    end
  end

  # ── SafeDecode ─────────────────────────────────────────────────────────────

  describe "SafeDecode" do
    alias SpeakEx.SafeDecode

    test "etf? returns true for valid magic byte 131" do
      assert SafeDecode.etf?(<<131, 97>>)  # 97 = atom "a" in ETF
      assert SafeDecode.etf?(<<131, 131, 19>>)  # nested ETF
    end

    test "etf? returns false for non-ETF binaries" do
      refute SafeDecode.etf?(<<0>>)
      refute SafeDecode.etf?(<<>>)
      refute SafeDecode.etf?(<<255, 131>>)  # magic in wrong position
    end

    test "safe_decode decodes well-formed ETF successfully" do
      etf = :erlang.term_to_binary(%{hello: "world", count: 42})
      assert SafeDecode.safe_decode(etf) == {:ok, %{hello: "world", count: 42}}
    end

    test "safe_decode returns :error for empty binary" do
      assert SafeDecode.safe_decode(<<>>) == :error
    end

    test "safe_decode returns :error for garbage bytes (not ETF)" do
      assert SafeDecode.safe_decode(<<1, 2, 3, 4, 5>>) == :error
    end

    test "safe_decode returns :error for corrupted ETF payload" do
      # 131 is magic, but payload is syntactically invalid
      assert SafeDecode.safe_decode(<<131, 9999::big>>) == :error
    end
  end

  # ── EtfStore ───────────────────────────────────────────────────────────────

  describe "EtfStore" do
    alias SpeakEx.EtfStore

    setup do
      path = Path.join(System.tmp_dir!(), "speak_ex_etf_store_#{:rand.uniform(1_000_000)}.dat")
      File.rm(path)
      on_exit(fn -> File.rm(path) end)
      {:ok, path: path}
    end

    test "frame/1 prepends 32-bit big-endian length prefix", %{path: _} do
      payload = :erlang.term_to_binary(%{a: 1})
      framed = EtfStore.frame(payload)

      <<size::32-big, rest::binary>> = framed
      assert size == byte_size(payload)
      assert rest == payload
    end

    test "save + newest_snapshot roundtrip", %{path: path} do
      snapshots = [
        %{action: :studied_lesson, book_id: "GAS", lesson_id: "GAS0001", at: 1000},
        %{action: :studied_lesson, book_id: "CAR", lesson_id: "CAR0002", at: 2000}
      ]

      for snap <- snapshots do
        binary = :erlang.term_to_binary(snap)
        assert EtfStore.save(path, binary) == :ok
      end

      {:ok, frames} = EtfStore.load(path)
      assert length(frames) == 2
      {:ok, newest} = EtfStore.newest_snapshot(frames)
      assert newest.book_id == "CAR"
      assert newest.lesson_id == "CAR0002"
    end

    test "load returns {:ok, []} for missing file (first launch)", %{path: path} do
      assert EtfStore.load(path) == {:ok, []}
    end

    test "newest_snapshot skips torn frames — older good snapshot wins", %{path: path} do
      good = :erlang.term_to_binary(%{lesson: "GAS0001", at: 1000})
      torn_tail = <<131, 255>>  # invalid ETF that starts with magic

      # Build a file with [good_frame, torn_frame_prefix, torn_tail]
      frame_good = EtfStore.frame(good)
      # Simulate a torn second frame — length prefix claims 500 bytes but only 2 available
      fake_len = <<500::32-big>>
      File.write!(path, frame_good <> fake_len <> torn_tail)

      {:ok, frames} = EtfStore.load(path)
      assert length(frames) == 1  # only the good frame
      {:ok, newest} = EtfStore.newest_snapshot(frames)
      assert newest.lesson == "GAS0001"
    end
  end

  # ── StudyHistory ────────────────────────────────────────────────────────────

  describe "StudyHistory" do
    alias SpeakEx.StudyHistory
    alias SpeakEx.StudyHistory.Event

    test "empty/0 returns empty list" do
      assert StudyHistory.empty() == []
    end

    test "append_opened_book prepends with empty lesson_id, action :opened_book" do
      trail = StudyHistory.empty()
      trail = StudyHistory.append_opened_book(trail, "GAS", 1000)

      assert length(trail) == 1
      assert hd(trail) == %Event{action: :opened_book, book_id: "GAS", lesson_id: "", at: 1000}
    end

    test "append_studied_lesson with completed: false → :studied_lesson" do
      trail = []
      trail = StudyHistory.append_studied_lesson(trail, "GAS", "GAS0001", 2000, false)

      assert hd(trail).action == :studied_lesson
      assert hd(trail).lesson_id == "GAS0001"
    end

    test "append_studied_lesson with completed: true → :completed_lesson" do
      trail = []
      trail = StudyHistory.append_studied_lesson(trail, "GAS", "GAS0001", 2000, true)

      assert hd(trail).action == :completed_lesson
    end

    test "resume_lesson finds most recent lesson in book, skips :opened_book" do
      trail =
        StudyHistory.empty()
        |> StudyHistory.append_opened_book("GAS", 1000)
        |> StudyHistory.append_studied_lesson("GAS", "GAS0002", 2000, false)
        |> StudyHistory.append_studied_lesson("CAR", "CAR0001", 3000, false)
        |> StudyHistory.append_studied_lesson("GAS", "GAS0005", 4000, true)

      assert StudyHistory.resume_lesson(trail, "GAS") == "GAS0005"
      assert StudyHistory.resume_lesson(trail, "CAR") == "CAR0001"
    end

    test "resume_lesson returns nil when book has only :opened_book events" do
      trail =
        StudyHistory.empty()
        |> StudyHistory.append_opened_book("GAS", 1000)

      assert StudyHistory.resume_lesson(trail, "GAS") == nil
      assert StudyHistory.resume_lesson(trail, "NOPE") == nil
    end

    test "resume_point returns {book_id, lesson_id} of newest study event globally" do
      trail =
        StudyHistory.empty()
        |> StudyHistory.append_studied_lesson("GAS", "GAS0001", 1000, false)
        |> StudyHistory.append_studied_lesson("CAR", "CAR0002", 2000, true)

      assert StudyHistory.resume_point(trail) == {"CAR", "CAR0002"}
    end

    test "resume_point skips :opened_book events" do
      trail =
        StudyHistory.empty()
        |> StudyHistory.append_opened_book("GAS", 1000)

      assert StudyHistory.resume_point(trail) == nil
    end

    test "events returns trail oldest-first" do
      trail =
        StudyHistory.empty()
        |> StudyHistory.append_studied_lesson("GAS", "GAS0001", 1000, false)
        |> StudyHistory.append_studied_lesson("CAR", "CAR0001", 2000, false)

      chronological = StudyHistory.events(trail)
      assert length(chronological) == 2
      assert hd(chronological).at == 1000  # oldest first
    end
  end
end
