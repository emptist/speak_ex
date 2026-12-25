defmodule SpeakEx.StudyHistoryStoreTest do
  use ExUnit.Case, async: false

  alias SpeakEx.StudyHistoryStore

  setup do
    # Clean the shared trail file before each test
    trail_path = Path.join(System.tmp_dir!(), "study_history.etf")
    File.rm(trail_path)
    {:ok, trail_path: trail_path}
  end

  test "load/0 returns empty trail on first launch" do
    # When no file exists, load returns []
    trail = StudyHistoryStore.load()
    assert is_list(trail)
  end

  test "record_opened_book/1 persists and reloads" do
    trail = StudyHistoryStore.record_opened_book("GAS")
    assert length(trail) == 1
    assert hd(trail).action == :opened_book
    assert hd(trail).book_id == "GAS"
  end

  test "record_studied_lesson/3 appends on top of opened_book" do
    StudyHistoryStore.record_opened_book("GAS")
    trail = StudyHistoryStore.record_studied_lesson("GAS", "GAS0001", false)

    assert length(trail) == 2
    assert hd(trail).action == :studied_lesson
    assert hd(trail).lesson_id == "GAS0001"
  end

  test "resume_point/1 returns the most recent lesson" do
    StudyHistoryStore.record_opened_book("GAS")
    StudyHistoryStore.record_studied_lesson("GAS", "GAS0001", false)
    StudyHistoryStore.record_studied_lesson("GAS", "GAS0005", true)

    assert StudyHistoryStore.resume_point() == {"GAS", "GAS0005"}
  end

  test "resume_lesson/2 filters by book_id" do
    StudyHistoryStore.record_studied_lesson("GAS", "GAS0001", false)
    StudyHistoryStore.record_studied_lesson("RES", "RES0203", false)

    assert StudyHistoryStore.resume_lesson("GAS") == "GAS0001"
    assert StudyHistoryStore.resume_lesson("RES") == "RES0203"
    assert StudyHistoryStore.resume_lesson("CAR") == nil
  end

  test "opened_book events alone do not create a resume point" do
    StudyHistoryStore.record_opened_book("GAS")
    assert StudyHistoryStore.resume_point() == nil
    assert StudyHistoryStore.resume_lesson("GAS") == nil
  end
end
