defmodule SimpleMCP.Tool do
  @moduledoc """
  Defines a tool that can be called via MCP.

  ## Schema DSL

  The input_schema uses a simple DSL:

      %{
        name: {:required, :string, description: "User's name"},
        age: {:optional, :integer, description: "User's age"},
        tags: {:optional, :array, items: :string, description: "List of tags"}
      }

  Supported types: :string, :integer, :number, :boolean, :array, :object

  For `:array` fields, pass `:items` as a schema type atom (`:string`, `:integer`,
  `:number`, `:boolean`, `:object`, `:array`) or a JSON Schema map (e.g.
  `%{type: :object, properties: %{...}}`). If `:items` is omitted on an `:array`
  field, it defaults to `%{"type" => "string"}` so every emitted array schema
  includes `"items"`.
  """

  @type schema_type :: :string | :integer | :number | :boolean | :array | :object
  @type items_schema :: schema_type() | map()
  @type field_def :: {:required | :optional, schema_type(), keyword()}

  @type t :: %__MODULE__{
          name: String.t(),
          description: String.t(),
          input_schema: map(),
          title: String.t() | nil,
          annotations: map() | nil
        }

  defstruct [:name, :description, :input_schema, :title, :annotations]

  # The four MCP tool hints, keyed by the Elixir name a caller writes.
  @hint_fields %{
    read_only: "readOnlyHint",
    destructive: "destructiveHint",
    idempotent: "idempotentHint",
    open_world: "openWorldHint"
  }

  @doc """
  Creates a new tool definition.

  Options (slice 318, both optional):

    * `:title` - a human-readable name, emitted as `title`.
    * `:annotations` - the MCP hints as a keyword list or map, any of `:read_only`,
      `:destructive`, `:idempotent`, `:open_world`, each a boolean. Only the hints
      given are emitted. An empty list counts as not set.

  A tool given neither is emitted exactly as it was before the options existed.
  """
  @spec new(String.t(), String.t(), map(), keyword()) :: t()
  def new(name, description, input_schema \\ %{}, opts \\ []) do
    %__MODULE__{
      name: name,
      description: description,
      input_schema: input_schema,
      title: Keyword.get(opts, :title),
      annotations: opts |> Keyword.get(:annotations, []) |> hint_fields()
    }
  end

  @doc """
  Converts the tool to MCP JSON schema format.
  """
  @spec to_mcp_format(t()) :: map()
  def to_mcp_format(%__MODULE__{} = tool) do
    %{
      "name" => tool.name,
      "description" => tool.description,
      "inputSchema" => build_json_schema(tool.input_schema)
    }
    |> put_when_set("title", tool.title)
    |> put_when_set("annotations", tool.annotations)
  end

  defp put_when_set(map, _key, nil), do: map
  defp put_when_set(map, key, value), do: Map.put(map, key, value)

  defp hint_fields(annotations) do
    annotations
    |> Map.new(&hint_field/1)
    |> present_hints()
  end

  defp present_hints(hints) when map_size(hints) == 0, do: nil
  defp present_hints(hints), do: hints

  defp hint_field({name, value}) when is_map_key(@hint_fields, name) and is_boolean(value) do
    {Map.fetch!(@hint_fields, name), value}
  end

  defp hint_field({name, value}) when is_map_key(@hint_fields, name) do
    raise ArgumentError, "annotation #{inspect(name)} must be a boolean, got: #{inspect(value)}"
  end

  defp hint_field({name, _value}) do
    raise ArgumentError, "unknown annotation #{inspect(name)}"
  end

  defp build_json_schema(schema) when is_map(schema) do
    {properties, required} = Enum.reduce(schema, {%{}, []}, &accumulate_property/2)
    assemble_schema(properties, required)
  end

  defp build_json_schema(_), do: %{"type" => "object", "properties" => %{}}

  defp accumulate_property({key, value}, {props, req}) do
    entry = build_property_entry(key, value)
    combine_property(entry, props, req)
  end

  defp build_property_entry(key, value) do
    key_str = to_string(key)
    {requirement, type, opts} = parse_field_def(value)
    {key_str, build_property(type, opts), requirement}
  end

  defp combine_property({key_str, prop, requirement}, props, req) do
    {Map.put(props, key_str, prop), accumulate_required(requirement, key_str, req)}
  end

  defp build_property(type, opts) do
    %{"type" => type_to_json_type(type)}
    |> put_when_set("description", Keyword.get(opts, :description))
    |> put_array_items(type, opts)
  end

  defp put_array_items(prop, :array, opts) do
    items =
      opts
      |> Keyword.get(:items, :string)
      |> build_items_schema()

    Map.put(prop, "items", items)
  end

  defp put_array_items(prop, _type, _opts), do: prop

  defp build_items_schema(:array) do
    %{"type" => "array", "items" => %{"type" => "string"}}
  end

  defp build_items_schema(type) when type in [:string, :integer, :number, :boolean, :object] do
    %{"type" => type_to_json_type(type)}
  end

  defp build_items_schema(schema) when is_map(schema) do
    normalize_schema_map(schema)
  end

  defp build_items_schema(other) do
    raise ArgumentError,
          "invalid :items schema for :array property, expected a schema type atom or map, got: #{inspect(other)}"
  end

  defp normalize_schema_map(map) when is_map(map) do
    map
    |> Map.new(&normalize_schema_entry/1)
    |> ensure_array_items()
  end

  defp normalize_schema_map(other) do
    raise ArgumentError,
          "invalid nested schema in :items, expected a map, got: #{inspect(other)}"
  end

  defp ensure_array_items(%{"type" => "array"} = normalized)
       when not is_map_key(normalized, "items") do
    Map.put(normalized, "items", %{"type" => "string"})
  end

  defp ensure_array_items(normalized), do: normalized

  defp normalize_schema_entry({key, value}) do
    key_str = to_string(key)
    {key_str, normalize_schema_value(key_str, value)}
  end

  @literal_schema_keys ~w(default const enum examples)

  defp normalize_schema_value(key, value) when key in @literal_schema_keys, do: value

  defp normalize_schema_value("type", type)
       when type in [:string, :integer, :number, :boolean, :array, :object] do
    type_to_json_type(type)
  end

  defp normalize_schema_value("type", type) when is_atom(type) do
    raise ArgumentError,
          "invalid :items schema type, expected one of :string, :integer, :number, :boolean, :array, :object, got: #{inspect(type)}"
  end

  defp normalize_schema_value("items", items), do: build_items_schema(items)

  defp normalize_schema_value("properties", props) when is_map(props) do
    Map.new(props, fn {k, v} -> {to_string(k), normalize_schema_map(v)} end)
  end

  defp normalize_schema_value("required", list) when is_list(list) do
    Enum.map(list, &to_string/1)
  end

  defp normalize_schema_value(_key, value) when is_map(value), do: normalize_schema_map(value)

  defp normalize_schema_value(_key, list) when is_list(list) do
    Enum.map(list, &normalize_list_item/1)
  end

  defp normalize_schema_value(_key, value), do: value

  defp normalize_list_item(value) when is_map(value), do: normalize_schema_map(value)
  defp normalize_list_item(value), do: value

  defp accumulate_required(:required, key_str, req), do: [key_str | req]
  defp accumulate_required(:optional, _key_str, req), do: req

  defp assemble_schema(properties, required) do
    result = %{"type" => "object", "properties" => properties}

    case required do
      [] -> result
      _ -> Map.put(result, "required", Enum.reverse(required))
    end
  end

  defp parse_field_def({requirement, type, opts}) when is_list(opts) do
    {requirement, type, opts}
  end

  defp parse_field_def({requirement, type}) do
    {requirement, type, []}
  end

  defp parse_field_def(value) do
    {:optional, :string, [description: inspect(value)]}
  end

  defp type_to_json_type(:string), do: "string"
  defp type_to_json_type(:integer), do: "integer"
  defp type_to_json_type(:number), do: "number"
  defp type_to_json_type(:boolean), do: "boolean"
  defp type_to_json_type(:array), do: "array"
  defp type_to_json_type(:object), do: "object"
  defp type_to_json_type(_), do: "string"
end
