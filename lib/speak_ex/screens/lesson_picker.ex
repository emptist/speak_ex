defmodule SpeakEx.Screens.LessonPicker do
  @moduledoc """
  Step 2 of the course picker: list lessons in a selected category,
  showing the first patient turn as a preview topic.

  ## Params

  - `:category` — the atom selected on CoursePicker
  - `:lesson_ids` — sorted list of dialogue IDs in this category
  """
  use Mob.Screen

  alias SpeakEx.Material.Loader

  def mount(%{category: category, lesson_ids: ids}, _session, socket) do
    lessons =
      Enum.map(ids, fn id ->
        path = Path.join([:code.priv_dir(:speak_ex), "assets", "transcripts", "#{id}.txt"])
        {:ok, dialogue} = Loader.parse_dialogue(path)
        lesson = Loader.to_lesson(dialogue)
        {id, lesson.title, length(lesson.phrases)}
      end)

    {:ok,
     socket
     |> Mob.Socket.assign(:category, category)
     |> Mob.Socket.assign(:lessons, lessons)
     |> Mob.List.put_renderer(:lesson_picker, &lesson_row/1)}
  end

  def render(assigns) do
    %{
      type: :list,
      props: %{
        id: :lesson_picker,
        items: [:header | assigns.lessons],
        background: :background,
        padding: :space_lg,
        fill_width: true,
        fill_height: true
      },
      children: []
    }
  end

  defp lesson_row(:header) do
    %{
      type: :column,
      props: %{fill_width: true},
      children: [
        %{
          type: :text,
          props: %{text: "Choose a Lesson", text_size: :xl, text_color: :on_surface},
          children: []
        },
        gap(4),
        %{
          type: :text,
          props: %{text: "Tap a dialogue to start coaching", text_size: :sm, text_color: :muted},
          children: []
        },
        gap(20)
      ]
    }
  end

  defp lesson_row({id, title, phrase_count}) do
    %{
      type: :box,
      props: %{
        fill_width: true,
        padding: :space_md,
        margin_bottom: 8,
        background: :surface_variant,
        on_tap: {:lesson_selected, id}
      },
      children: [
        %{
          type: :row,
          props: %{fill_width: true, align: :center},
          children: [
            %{
              type: :column,
              props: %{fill_width: true},
              children: [
                %{
                  type: :text,
                  props: %{text: title, text_size: :md, text_color: :on_surface},
                  children: []
                },
                %{
                  type: :text,
                  props: %{text: "#{phrase_count} practice phrases", text_size: :sm, text_color: :muted},
                  children: []
                }
              ]
            },
            %{
              type: :text,
              props: %{text: "›", text_size: :xl, text_color: :primary},
              children: []
            }
          ]
        }
      ]
    }
  end

  def handle_info({:tap, {:lesson_selected, id}}, socket) do
    {:noreply, Mob.Socket.push_screen(socket, SpeakEx.Screens.CoachingScreen, %{lesson_id: id})}
  end

  def handle_info(_msg, socket), do: {:noreply, socket}

  defp gap(size), do: %{type: :spacer, props: %{size: size}, children: []}
end
