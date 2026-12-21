defmodule SpeakEx.EtfStore do
  @moduledoc """
  Length-prefixed append-only ETF frame store.

  ## File format (from speak_engl history_store.gleam)

      file  = frame₁ frame₂ … frameₙ
      frame = <<length:32-big, payload>>   payload = term_to_binary(term)

  Each save appends a **full snapshot**, so the file is append-only and the
  newest decodable frame wins: older frames are free backups, and a torn tail
  from a crash mid-write simply drops the incomplete frame.

  ## READS

  - path (filesystem location)
  - raw binary file content

  ## WRITES

  - length-prefixed frame binary (append to file)
  - `{:ok, term} | :error` — the newest successfully-decoded snapshot

  ## DEPENDS ON

  `SpeakEx.SafeDecode` for the decode boundary; standard library `File` and
  `:file.write_file/3` with `:append` flag for IO.

  ## Why not Ecto

  Study history and course metadata are append-only event trails — exactly
  what this format optimises for. An Ecto table with INSERTs adds a schema
  migration, a connection pool, and query overhead for data that is
  fundamentally "write once, read the whole thing back". ETF frames give us
  crash-safe writes with no schema versioning.
  """

  alias SpeakEx.SafeDecode

  @doc """
  Build one length-prefixed frame from an ETF payload binary.

  Four bytes because the payload is an arbitrary byte stream — it cannot be
  newline-delimited. Big-endian to match speak_engl and give us predictable
  byte-level inspection in `xxd` / `hexdump`.
  """
  @spec frame(binary()) :: binary()
  def frame(payload) do
    size = byte_size(payload)
    <<size::32-big, payload::binary>>
  end

  @doc """
  Append one frame to the trail at `path`. Creates the file if missing.

  Returns `:ok | {:error, reason}` — the reason is an atom from
  `:file.write_file` (e.g. `:enoent`, `:eacces`), not a string.
  """
  @spec save(String.t(), binary()) :: :ok | {:error, atom()}
  def save(path, snapshot_binary) do
    :file.write_file(path, frame(snapshot_binary), [:append])
  end

  @doc """
  Walk every complete frame in the file at `path`, skip payloads that are not
  ETF magic byte 131 or don't decode cleanly, return only the payloads that do.

  A missing file (first launch) returns `{:ok, []}` — not an error. A file
  whose every frame is corrupted also returns `{:ok, []}` — "no decodable
  snapshots" is different from "IO error".
  """
  @spec load(String.t()) :: {:ok, [binary()]} | {:error, atom()}
  def load(path) do
    case File.read(path) do
      {:ok, data} -> {:ok, walk(data, [])}
      {:error, :enoent} -> {:ok, []}
      {:error, reason} -> {:error, reason}
    end
  end

  # Walk file bytes, collect complete decodable payloads oldest-first.
  # A torn length prefix (fewer than 4 bytes left) or insufficient remainder
  # byte size → stop; a payload that fails ETF magic check → skip and continue.
  defp walk(<<size::32-big, remainder::bits>>, acc) do
    if byte_size(remainder) >= size do
      <<payload::binary-size(^size), tail::bits>> = remainder

      if SafeDecode.etf?(payload) do
        walk(tail, [payload | acc])
      else
        # Not ETF — skip this payload (keep walking, maybe the rest is good)
        walk(tail, acc)
      end
    else
      # Torn tail: remainder is smaller than claimed size — stop here
      Enum.reverse(acc)
    end
  end

  defp walk(_remaining, acc), do: Enum.reverse(acc)

  @doc """
  The most recent frame that decodes without raising, or `:error` if none
  decode cleanly. Walks newest-first; the first frame that passes
  `SafeDecode.safe_decode/1` wins.

  Use this for "what was the last good snapshot" rather than walking
  the whole list yourself.
  """
  @spec newest_snapshot([binary()]) :: {:ok, term()} | :error
  def newest_snapshot(frames) do
    frames
    |> Enum.reverse()
    |> Enum.find_value(:error, &SafeDecode.safe_decode/1)
  end
end
