defmodule SimpleMCP.ToolArrayItemsTest do
  @moduledoc """
  Verifies that every `:array` property emitted by `SimpleMCP.Tool.to_mcp_format/1`
  includes a valid JSON Schema `items` definition, as required by strict tool-schema
  validators such as Gemini.
  """
  use ExUnit.Case, async: true

  alias SimpleMCP.Tool

  describe "array items option" do
    test "emits items for primitive schema type atoms" do
      tool =
        Tool.new("example", "Example tool", %{
          tags: {:optional, :array, items: :string, description: "Tag names"},
          ids: {:required, :array, items: :integer, description: "Record IDs"},
          scores: {:optional, :array, items: :number},
          flags: {:optional, :array, items: :boolean},
          records: {:optional, :array, items: :object}
        })

      props = Tool.to_mcp_format(tool)["inputSchema"]["properties"]

      assert props["tags"] == %{
               "type" => "array",
               "description" => "Tag names",
               "items" => %{"type" => "string"}
             }

      assert props["ids"] == %{
               "type" => "array",
               "description" => "Record IDs",
               "items" => %{"type" => "integer"}
             }

      assert props["scores"] == %{"type" => "array", "items" => %{"type" => "number"}}
      assert props["flags"] == %{"type" => "array", "items" => %{"type" => "boolean"}}
      assert props["records"] == %{"type" => "array", "items" => %{"type" => "object"}}
    end

    test "defaults omitted items on :array to string" do
      tool =
        Tool.new("legacy", "Legacy array without items option", %{
          tags: {:optional, :array, description: "Tags"}
        })

      props = Tool.to_mcp_format(tool)["inputSchema"]["properties"]

      assert props["tags"] == %{
               "type" => "array",
               "description" => "Tags",
               "items" => %{"type" => "string"}
             }
    end

    test "normalizes map items schema including nested object properties and arrays" do
      tool =
        Tool.new("experiment", "Create experiment", %{
          variants:
            {:required, :array,
             items: %{
               type: :object,
               properties: %{
                 name: %{type: :string, description: "Variant name"},
                 type: %{type: :string, description: "Property literally named type"},
                 labels: %{type: :array, items: :string},
                 untyped_nested: %{type: :array}
               },
               required: [:name]
             },
             description: "Experiment variants"}
        })

      props = Tool.to_mcp_format(tool)["inputSchema"]["properties"]

      assert props["variants"] == %{
               "type" => "array",
               "description" => "Experiment variants",
               "items" => %{
                 "type" => "object",
                 "properties" => %{
                   "name" => %{"type" => "string", "description" => "Variant name"},
                   "type" => %{
                     "type" => "string",
                     "description" => "Property literally named type"
                   },
                   "labels" => %{"type" => "array", "items" => %{"type" => "string"}},
                   "untyped_nested" => %{"type" => "array", "items" => %{"type" => "string"}}
                 },
                 "required" => ["name"]
               }
             }
    end

    test "handles nested :array atom items" do
      tool = Tool.new("matrix", "2D array", %{rows: {:required, :array, items: :array}})

      assert Tool.to_mcp_format(tool)["inputSchema"]["properties"]["rows"] == %{
               "type" => "array",
               "items" => %{"type" => "array", "items" => %{"type" => "string"}}
             }
    end

    test "ignores items on non-array properties" do
      tool = Tool.new("plain", "Plain", %{name: {:required, :string, description: "Name"}})

      assert Tool.to_mcp_format(tool)["inputSchema"]["properties"]["name"] == %{
               "type" => "string",
               "description" => "Name"
             }
    end

    test "raises ArgumentError on invalid items option" do
      tool = Tool.new("bad", "Bad", %{tags: {:optional, :array, items: 123}})

      assert_raise ArgumentError, ~r/invalid :items schema/, fn ->
        Tool.to_mcp_format(tool)
      end
    end

    test "raises ArgumentError on non-map nested property schema or unknown atom type" do
      bad_nested =
        Tool.new("bad_nested", "Bad nested", %{
          items:
            {:optional, :array, items: %{type: :object, properties: %{n: {:required, :string}}}}
        })

      assert_raise ArgumentError, ~r/invalid nested schema/, fn ->
        Tool.to_mcp_format(bad_nested)
      end

      bad_type =
        Tool.new("bad_type", "Bad type", %{
          scores: {:optional, :array, items: %{type: :float}}
        })

      assert_raise ArgumentError, ~r/invalid :items schema type/, fn ->
        Tool.to_mcp_format(bad_type)
      end
    end

    test "preserves literal schema keywords without rewriting them as schemas" do
      tool =
        Tool.new("literals", "Literal values", %{
          configs:
            {:optional, :array,
             items: %{
               type: :object,
               default: %{"type" => "array"},
               examples: [%{"type" => "array"}],
               enum: [%{"type" => "array"}]
             }}
        })

      items = Tool.to_mcp_format(tool)["inputSchema"]["properties"]["configs"]["items"]
      assert items["default"] == %{"type" => "array"}
      assert items["examples"] == [%{"type" => "array"}]
      assert items["enum"] == [%{"type" => "array"}]
    end
  end
end
