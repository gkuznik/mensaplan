defmodule Mensaplan.Notifications.Matcher do
  @moduledoc """
  Safe, strictly linear-time dish name matcher.

  Matching is case-insensitive, Unicode-normalized, and strictly anchored from
  start to end of the dish name. Only `*` (zero or more characters) and `|`
  (logical OR between alternatives) are treated as special characters; all
  other characters (such as `?`, `^`, `$`, `(`, `)`, `.`, `+`) are matched
  literally.

  Matches against both German (`name_de`) and English (`name_en`) dish names.
  """

  import Kernel, except: [match?: 2]

  alias Mensaplan.Mensa.Dish

  @max_length 100
  @max_branches 5
  @max_wildcards_per_branch 8
  @min_literal_chars 3

  @type branch :: {:exact, String.t()} | {:glob, String.t(), [String.t()], String.t()}
  @type compiled :: [branch()]

  @doc """
  Validates a user-supplied pattern string against length, branch count,
  wildcard count, and minimum literal character bounds.
  """
  @spec validate(term()) :: :ok | {:error, String.t()}
  def validate(pattern) when is_binary(pattern) do
    trimmed = String.trim(pattern)

    cond do
      trimmed == "" ->
        {:error, "pattern can't be blank"}

      String.length(trimmed) > @max_length ->
        {:error, "pattern must be at most #{@max_length} characters"}

      true ->
        branches = trimmed |> String.split("|") |> Enum.map(&String.trim/1)

        cond do
          length(branches) > @max_branches ->
            {:error, "pattern can have at most #{@max_branches} alternatives (|)"}

          Enum.any?(branches, &(&1 == "")) ->
            {:error, "alternatives separated by | can't be empty"}

          true ->
            validate_branches(branches)
        end
    end
  end

  def validate(_), do: {:error, "pattern must be a string"}

  @doc """
  Compiles a valid pattern into a list of linear-time match branches.
  """
  @spec compile(String.t()) :: {:ok, compiled()} | {:error, String.t()}
  def compile(pattern) do
    with :ok <- validate(pattern) do
      compiled =
        pattern
        |> String.trim()
        |> String.split("|")
        |> Enum.map(&compile_branch/1)

      {:ok, compiled}
    end
  end

  @doc """
  Compiles a pattern, raising `ArgumentError` if invalid.
  """
  @spec compile!(String.t()) :: compiled()
  def compile!(pattern) do
    case compile(pattern) do
      {:ok, compiled} -> compiled
      {:error, reason} -> raise ArgumentError, "invalid notification pattern: #{reason}"
    end
  end

  @doc """
  Returns `true` if `text` matches the compiled pattern (or raw pattern string).
  """
  @spec match?(compiled() | String.t(), String.t() | nil) :: boolean()
  def match?(_pattern, nil), do: false
  def match?(_pattern, ""), do: false

  def match?(pattern, text) when is_binary(pattern) and is_binary(text) do
    case compile(pattern) do
      {:ok, compiled} -> match?(compiled, text)
      {:error, _} -> false
    end
  end

  def match?(compiled, text) when is_list(compiled) and is_binary(text) do
    normalized = Dish.normalize_name(text)
    Enum.any?(compiled, &match_branch?(&1, normalized))
  end

  @doc """
  Returns `true` if either `dish.name_de` or `dish.name_en` matches the pattern.
  """
  @spec match_dish?(compiled() | String.t(), map()) :: boolean()
  def match_dish?(compiled, dish) when is_map(dish) do
    match?(compiled, Map.get(dish, :name_de)) or match?(compiled, Map.get(dish, :name_en))
  end

  @doc """
  Converts a valid pattern into escaped PostgreSQL `ILIKE` expressions
  (strictly start-to-end) for fast live preview filtering.
  """
  @spec to_ilike_patterns(String.t()) :: {:ok, [String.t()]} | {:error, String.t()}
  def to_ilike_patterns(pattern) do
    with {:ok, compiled} <- compile(pattern) do
      ilikes =
        Enum.map(compiled, fn
          {:exact, exact} ->
            escape_ilike(exact)

          {:glob, first, middles, last} ->
            ([first] ++ middles ++ [last])
            |> Enum.map(&escape_ilike/1)
            |> Enum.join("%")
        end)

      {:ok, ilikes}
    end
  end

  defp validate_branches(branches) do
    Enum.reduce_while(branches, :ok, fn branch, :ok ->
      collapsed = collapse_wildcards(branch)
      wildcard_count = count_wildcards(collapsed)

      literal_count =
        collapsed
        |> String.replace("*", "")
        |> String.replace(~r/\s+/u, "")
        |> String.length()

      cond do
        wildcard_count > @max_wildcards_per_branch ->
          {:halt,
           {:error,
            "each alternative can have at most #{@max_wildcards_per_branch} wildcards (*)"}}

        literal_count < @min_literal_chars ->
          {:halt,
           {:error,
            "each alternative must contain at least #{@min_literal_chars} non-wildcard characters"}}

        true ->
          {:cont, :ok}
      end
    end)
  end

  defp compile_branch(branch) do
    collapsed = branch |> String.trim() |> collapse_wildcards()

    case String.split(collapsed, "*") do
      [exact] ->
        {:exact, Dish.normalize_name(exact)}

      [first | rest] ->
        {middles, [last]} = Enum.split(rest, -1)

        first_norm = normalize_segment(first, :leading)
        last_norm = normalize_segment(last, :trailing)

        middles_norm =
          middles
          |> Enum.map(&normalize_segment(&1, :interior))
          |> Enum.reject(&(&1 == ""))

        {:glob, first_norm, middles_norm, last_norm}
    end
  end

  defp match_branch?({:exact, exact}, text), do: text == exact

  defp match_branch?({:glob, first, middles, last}, text) do
    first_size = byte_size(first)
    last_size = byte_size(last)
    text_size = byte_size(text)

    if text_size < first_size + last_size do
      false
    else
      if String.starts_with?(text, first) do
        rest = binary_part(text, first_size, text_size - first_size)

        if String.ends_with?(rest, last) do
          middle_haystack = binary_part(rest, 0, byte_size(rest) - last_size)
          match_middles?(middles, middle_haystack, 0)
        else
          false
        end
      else
        false
      end
    end
  end

  defp match_middles?([], _haystack, _offset), do: true

  defp match_middles?([chunk | rest], haystack, offset) do
    remaining = byte_size(haystack) - offset

    if remaining < byte_size(chunk) do
      false
    else
      case :binary.match(haystack, chunk, scope: {offset, remaining}) do
        {pos, len} -> match_middles?(rest, haystack, pos + len)
        :nomatch -> false
      end
    end
  end

  # Normalizes a literal segment between `*` wildcards to align with
  # Dish.normalize_name/1 while preserving boundary spaces adjacent to `*`.
  defp normalize_segment("", _position), do: ""

  defp normalize_segment(segment, position) do
    normalized =
      segment
      |> String.normalize(:nfc)
      |> String.replace("\u00A0", " ")
      |> String.downcase()
      |> String.replace(~r/[–—−]/u, "-")
      |> String.replace(~r/\s*([-\/])\s*/u, "\\1")
      |> String.replace(~r/\s+([,.;:)])/u, "\\1")
      |> String.replace(~r/\(\s+/u, "(")
      |> String.replace(~r/\s+/u, " ")

    case position do
      :leading -> String.trim_leading(normalized)
      :trailing -> String.trim_trailing(normalized)
      :interior -> normalized
    end
  end

  defp collapse_wildcards(str), do: String.replace(str, ~r/\*+/, "*")

  defp count_wildcards(str) do
    str
    |> String.graphemes()
    |> Enum.count(&(&1 == "*"))
  end

  defp escape_ilike(segment) do
    segment
    |> String.replace("\\", "\\\\")
    |> String.replace("%", "\\%")
    |> String.replace("_", "\\_")
  end
end
