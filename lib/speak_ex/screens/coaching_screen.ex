defmodule SpeakEx.Screens.CoachingScreen do
  @moduledoc """
  The active coaching loop — what the learner actually practices with.

  ## READS

  - `priv/assets/split/{ID}/manifest.etf` — turn-level timing + audio file mapping
  - `priv/assets/split/{ID}/turn_*.mp3` — per-turn audio clips

  ## WRITES

  On each turn completion:
  - Appends a `StudyHistory.Event` (ETF append-only) — see StudyHistory module.
  - No direct Mob.Speech / Mob.Audio calls yet (R2.5).

  ## Manifest format (decoded)

      {:manifest, "RES0203", "RES0203.mp3", "RES0203.txt", total_duration_seconds, [
        {:manifest_turn, idx, {:label_doctor, :speaker_a}, text, word_count,
         start_sec, end_sec, duration_sec, "turn_0000.mp3"},
        ...
      ]}

  ## Coaching loop state machine

      Idle → PlayingTurn(idx) → Listening(idx) → Scoring(idx) → Next(idx+1) → Done

  For R2 (this commit), we implement the **state transitions** as assigns.
  Actual audio playback and STT come in R2.5.
  """
  use Mob.Screen

  alias SpeakEx.Material.Loader
  alias SpeakEx.StudyHistoryStore

  def mount(%{lesson_id: lesson_id}, _session, socket) do
    manifest = load_manifest(lesson_id)
    lesson = load_lesson(lesson_id)

    {:ok,
     socket
     |> Mob.Socket.assign(:lesson_id, lesson_id)
     |> Mob.Socket.assign(:lesson, lesson)
     |> Mob.Socket.assign(:manifest, manifest)
     |> Mob.Socket.assign(:turn_index, 0)
     |> Mob.Socket.assign(:phase, :idle)}
  end

  # ── State transitions ────────────────────────────────────────────────────

  @doc "Play the current turn's audio clip via Mob.Audio."
  def start(socket) do
    current = current_turn(socket)
    audio_path = turn_audio_path(socket.assigns.lesson_id, current.audio_file)

    socket
    |> Mob.Audio.play(audio_path)
    |> Mob.Socket.assign(:phase, :playing)
  end

  def turn_complete(socket) do
    # R2.5: Mob.Speech.record → STT → compare
    next_idx = socket.assigns.turn_index + 1

    # Record study progress for resume
    StudyHistoryStore.record_studied_lesson(
      socket.assigns.lesson_id,
      socket.assigns.lesson_id,
      false
    )

    socket
    |> Mob.Audio.stop_playback()
    |> Mob.Socket.assign(:turn_index, next_idx)
    |> Mob.Socket.assign(:phase, :idle)
  end

  # ── Render ────────────────────────────────────────────────────────────────

  def render(assigns) do
    current = current_turn(assigns)

    %{
      type: :column,
      props: %{
        fill_width: true,
        fill_height: true,
        padding: :space_lg,
        background: :background
      },
      children: [
        progress_header(assigns),
        gap(32),
        turn_card(current, assigns.phase),
        gap(32),
        controls(assigns)
      ]
    }
  end

  defp progress_header(assigns) do
    total = length(assigns.manifest.turns)
    current = assigns.turn_index + 1

    %{
      type: :row,
      props: %{fill_width: true, align: :center},
      children: [
        %{
          type: :text,
          props: %{text: assigns.lesson.title, text_size: :lg, text_color: :on_surface, font_weight: "medium"},
          children: []
        },
        %{
          type: :spacer,
          props: %{weight: 1},
          children: []
        },
        %{
          type: :text,
          props: %{text: "#{min(current, total)} / #{total}", text_size: :sm, text_color: :muted},
          children: []
        }
      ]
    }
  end

  defp turn_card(turn, phase) do
    role_label = if turn.role == :doctor, do: "Doctor", else: "Patient"

    %{
      type: :box,
      props: %{
        fill_width: true,
        padding: :space_lg,
        background: :surface_variant
      },
      children: [
        %{
          type: :text,
          props: %{text: role_label, text_size: :sm, text_color: :primary, font_weight: "medium"},
          children: []
        },
        gap(8),
        %{
          type: :text,
          props: %{text: turn.text, text_size: :lg, text_color: :on_surface},
          children: []
        },
        gap(12),
        %{
          type: :text,
          props: %{text: phase_label(phase), text_size: :sm, text_color: :muted},
          children: []
        }
      ]
    }
  end

  defp phase_label(:idle), do: "Ready — tap Start to hear this turn"
  defp phase_label(:playing), do: "🔊 Playing..."
  defp phase_label(:listening), do: "🎤 Listening — speak now..."
  defp phase_label(:scoring), do: "✓ Scoring..."

  defp controls(_assigns) do
    %{
      type: :row,
      props: %{fill_width: true, align: :center},
      children: [
        control_button("Skip", :skip_turn, :surface),
        %{type: :spacer, props: %{size: 16}, children: []},
        control_button("Start", :start_turn, :primary),
        %{type: :spacer, props: %{size: 16}, children: []},
        control_button("Next", :next_turn, :surface)
      ]
    }
  end

  defp control_button(label, action, color) do
    %{
      type: :box,
      props: %{
        padding: :space_md,
        background: color,
        on_tap: {:coach_action, action}
      },
      children: [
        %{
          type: :text,
          props: %{text: label, text_size: :md, text_color: :on_surface, text_align: "center"},
          children: []
        }
      ]
    }
  end

  # ── Events ────────────────────────────────────────────────────────────────

  def handle_info({:tap, {:coach_action, :start_turn}}, socket) do
    {:noreply, start(socket)}
  end

  def handle_info({:tap, {:coach_action, :skip_turn}}, socket) do
    {:noreply, turn_complete(socket)}
  end

  def handle_info({:tap, {:coach_action, :next_turn}}, socket) do
    {:noreply, turn_complete(socket)}
  end

  def handle_info({:audio, :playback_finished, _meta}, socket) do
    # Auto-advance when the clip finishes playing
    {:noreply, turn_complete(socket)}
  end

  def handle_info({:audio, :playback_error, %{reason: reason}}, socket) do
    # Gracefully degrade — still advance the turn so the learner can continue
    require Logger
    Logger.warning("playback error: #{inspect(reason)}")
    {:noreply, turn_complete(socket)}
  end

  def handle_info(_msg, socket), do: {:noreply, socket}

  # ── Helpers ───────────────────────────────────────────────────────────────

  defp current_turn(%{assigns: %{manifest: manifest, turn_index: idx}}) do
    Enum.at(manifest.turns, idx, %{text: "—", role: :doctor})
  end

  @doc "Load manifest.etf for a lesson. Public for testing; returns empty turns on missing file."
  def load_manifest(lesson_id) do
    path = Path.join([:code.priv_dir(:speak_ex), "assets", "split", lesson_id, "manifest.etf"])

    case File.read(path) do
      {:ok, data} ->
        {:manifest, _id, _mp3, _txt, duration, turns} = :erlang.binary_to_term(data)

        %{
          lesson_id: lesson_id,
          duration: duration,
          turns: Enum.map(turns, &decode_turn/1)
        }

      {:error, _} ->
        # Fallback: use transcript only (no split audio)
        %{lesson_id: lesson_id, duration: 0.0, turns: []}
    end
  end

  @doc "Decode one `{:manifest_turn, ...}` tuple into a plain map. Public for testing."
  def decode_turn({:manifest_turn, idx, {:label_doctor, _spk}, text, words, start, _end, dur, mp3}) do
    %{index: idx, role: :doctor, text: text, words: words, start: start, duration: dur, audio_file: mp3}
  end

  def decode_turn({:manifest_turn, idx, {:label_patient, _spk}, text, words, start, _end, dur, mp3}) do
    %{index: idx, role: :patient, text: text, words: words, start: start, duration: dur, audio_file: mp3}
  end

  defp load_lesson(lesson_id) do
    path = Path.join([:code.priv_dir(:speak_ex), "assets", "transcripts", "#{lesson_id}.txt"])
    {:ok, dialogue} = Loader.parse_dialogue(path)
    Loader.to_lesson(dialogue)
  end

  @doc "Build the full path to a turn's mp3 file. Public for testing."
  def turn_audio_path(lesson_id, audio_file) do
    Path.join([:code.priv_dir(:speak_ex), "assets", "split", lesson_id, audio_file])
  end

  defp gap(size), do: %{type: :spacer, props: %{size: size}, children: []}
end
