defmodule SpeakEx.Screens.CoursePicker do
  @moduledoc """
  Step 1 of the three-step course picker (per transaction-a-course-selection-plan.md):
  pick a clinical category / book, then drill into lessons.

  ## READS

  - `SpeakEx.Material.Loader.list_transcript_ids/0` — all available dialogues
  - Grouped by `:category` atom derived from file stem prefix

  ## WRITES

  Pure render — no side effects beyond pushing the next screen on tap.

  ## Categories shown

  GAS (Gastrointestinal), CAR (Cardiology), RES (Respiratory),
  MSK (Musculoskeletal), DER (Dermatology), GEN (General).
  """
  use Mob.Screen

  alias SpeakEx.Material.Loader

  @category_labels %{
    gas: "Gastrointestinal",
    car: "Cardiology",
    res: "Respiratory",
    msk: "Musculoskeletal",
    der: "Dermatology",
    gen: "General",
    text: "Text"
  }

  def mount(_params, _session, socket) do
    ids = Loader.list_transcript_ids()

    by_category =
      ids
      |> Enum.map(fn id ->
        path = Path.join([:code.priv_dir(:speak_ex), "assets", "transcripts", "#{id}.txt"])
        {:ok, d} = Loader.parse_dialogue(path)
        {d.category, id}
      end)
      |> Enum.group_by(fn {cat, _id} -> cat end, fn {_cat, id} -> id end)

    {:ok,
     socket
     |> Mob.Socket.assign(:by_category, by_category)
     |> Mob.List.put_renderer(:course_picker, &category_row/1)}
  end

  def render(assigns) do
    categories =
      assigns.by_category
      |> Enum.map(fn {cat, ids} -> {cat, length(ids)} end)
      |> Enum.sort_by(fn {_cat, count} -> -count end)

    %{
      type: :list,
      props: %{
        id: :course_picker,
        items: [:header | categories],
        background: :background,
        padding: :space_lg,
        fill_width: true,
        fill_height: true
      },
      children: []
    }
  end

  defp category_row(:header) do
    %{
      type: :column,
      props: %{fill_width: true},
      children: [
        %{
          type: :text,
          props: %{text: "Choose a Book", text_size: :xl, text_color: :on_surface},
          children: []
        },
        gap(4),
        %{
          type: :text,
          props: %{text: "272 dialogues across 6 clinical categories", text_size: :sm, text_color: :muted},
          children: []
        },
        gap(20)
      ]
    }
  end

  defp category_row({category, count}) do
    label = Map.get(@category_labels, category, Atom.to_string(category))

    %{
      type: :box,
      props: %{
        fill_width: true,
        padding: :space_md,
        margin_bottom: 8,
        background: :surface_variant,
        on_tap: {:category_selected, category}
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
                  props: %{text: label, text_size: :lg, text_color: :on_surface, font_weight: "medium"},
                  children: []
                },
                %{
                  type: :text,
                  props: %{text: "#{count} lessons", text_size: :sm, text_color: :muted},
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

  def handle_info({:tap, {:category_selected, category}}, socket) do
    ids =
      socket.assigns.by_category
      |> Map.get(category, [])
      |> Enum.sort()

    {:noreply, Mob.Socket.push_screen(socket, SpeakEx.Screens.LessonPicker, %{
      category: category,
      lesson_ids: ids
    })}
  end

  def handle_info(_msg, socket), do: {:noreply, socket}

  defp gap(size), do: %{type: :spacer, props: %{size: size}, children: []}
end
