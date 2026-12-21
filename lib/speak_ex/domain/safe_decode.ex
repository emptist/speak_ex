defmodule SpeakEx.SafeDecode do
  @moduledoc """
  Safe `binary_to_term` boundary for on-disk ETF deserialisation.

  ## READS

  Arbitrary binary — expected to be ETF (term_to_binary output), but may be
  truncated, corrupted, or a torn tail from a crash mid-write.

  ## WRITES

  `{:ok, value}` on success, `:error` on any failure.

  ## DEPENDS ON

  `:erlang.binary_to_term/1` and its three failure modes (`:error`, `:exit`,
  uncaught `:throw`).

  ## Design rules (from speak_engl history_codec.ex)

  `term_to_binary` always produces syntactically valid ETF — write side is
  fine. But a truncated or corrupted ETF still starts with magic byte 131
  (so magic-byte filters alone are insufficient) and then raises inside
  `binary_to_term/1`. Every caller that decodes ETF from disk MUST use
  `safe_decode/1`, never the unchecked fast path.

  ## Rationale for a separate module

  Every site that deserialises on-disk ETF needs exactly this try/rescue/catch
  boundary. Inlining it would create drift between call sites and miss the
  `:throw` case that an inline pattern match would silently drop.
  """

  @etf_magic 131

  @doc """
  True when the binary begins with the ETF magic byte 131.

  A quick filter — a passing result does NOT guarantee decodability
  (truncated payloads still start with 131), but a failing result guarantees
  the payload is not ETF at all and can be skipped without touching the
  potentially-raising `binary_to_term`.
  """
  @spec etf?(binary()) :: boolean()
  def etf?(<<@etf_magic, _::bits>>), do: true
  def etf?(_), do: false

  @doc """
  Decode ETF, return `{:ok, value}` or `:error` on any failure.

  Wraps all three failure modes Erlang can throw from `binary_to_term`:
  `error`, `exit`, and uncaught throw. Catches `error:badarg`,
  `error:function_clause`, `exit:{:killed, _}`, and any throw that bubbles up.

  Returns `:error` (no second value) intentionally — the caller already
  knows which file it just read; adding a `{:error, reason}` tuple would
  invent information we don't reliably have from Erlang's error channels.
  """
  @spec safe_decode(binary()) :: {:ok, term()} | :error
  def safe_decode(binary) do
    try do
      {:ok, :erlang.binary_to_term(binary)}
    rescue
      _ -> :error
    catch
      :exit, _ -> :error
      :throw, _ -> :error
    end
  end
end
