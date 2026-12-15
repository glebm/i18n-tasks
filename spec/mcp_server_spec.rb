# frozen_string_literal: true

require "spec_helper"
require "i18n/tasks/mcp/server"

RSpec.describe "MCP server" do
  let(:config) { {base_locale: "en", locales: %w[en es ru]} }
  let(:files) do
    {
      "config/i18n-tasks.yml" => config.to_yaml,
      "config/locales/en.yml" => {"en" => {
        "greeting" => "Hello, %{name}!",
        "farewell" => "Goodbye",
        "apples" => {"one" => "%{count} apple", "other" => "%{count} apples"},
        "unused_thing" => "Nope"
      }}.to_yaml,
      "config/locales/es.yml" => {"es" => {"farewell" => "Adiós"}}.to_yaml,
      "config/locales/ru.yml" => {"ru" => {"farewell" => "До свидания"}}.to_yaml,
      "app/views/index.html.erb" => <<~ERB
        <%= t "greeting", name: "x" %>
        <%= t "farewell" %>
        <%= t "apples", count: 2 %>
        <%= t "welcome", default: "Welcome %{user}" %>
      ERB
    }
  end
  let(:server) { I18n::Tasks::MCP::Server.new(task_factory: -> { I18n::Tasks::BaseTask.new }) }

  around do |ex|
    TestCodebase.setup(files)
    TestCodebase.in_test_app_dir { ex.call }
    TestCodebase.teardown
  end

  def request(method, params = nil, id: 1)
    message = {"jsonrpc" => "2.0", "id" => id, "method" => method}
    message["params"] = params if params
    JSON.parse(JSON.generate(server.handle(message)))
  end

  def call_tool(name, arguments = {})
    result = request("tools/call", {"name" => name, "arguments" => arguments})["result"]
    expect(result["isError"]).to be(false), result["content"].inspect
    expect(JSON.parse(result["content"][0]["text"])).to eq(result["structuredContent"])
    result["structuredContent"]
  end

  def tool_error(name, arguments = {})
    result = request("tools/call", {"name" => name, "arguments" => arguments})["result"]
    expect(result["isError"]).to be(true)
    result["content"][0]["text"]
  end

  def locale_file(locale)
    YAML.load_file("config/locales/#{locale}.yml")[locale]
  end

  describe "initialize" do
    it "agrees on a protocol version the client asks for and lists the capabilities" do
      result = request("initialize", {"protocolVersion" => "2025-06-18", "capabilities" => {}})["result"]
      expect(result["protocolVersion"]).to eq("2025-06-18")
      expect(result["capabilities"].keys).to contain_exactly("tools", "prompts")
      expect(result["serverInfo"]).to include("name" => "i18n-tasks", "version" => I18n::Tasks::VERSION)
      expect(result["instructions"]).to include("write_translations")
    end

    it "answers with its latest version when the client's is unknown" do
      result = request("initialize", {"protocolVersion" => "1999-01-01"})["result"]
      expect(result["protocolVersion"]).to eq(I18n::Tasks::MCP::Server::PROTOCOL_VERSIONS.first)
    end
  end

  describe "JSON-RPC" do
    it "does not answer notifications" do
      expect(server.handle({"jsonrpc" => "2.0", "method" => "notifications/initialized"})).to be_nil
    end

    it "answers ping" do
      expect(request("ping")).to eq("jsonrpc" => "2.0", "id" => 1, "result" => {})
    end

    it "reports unknown methods, unknown tools, invalid requests and invalid JSON" do
      expect(request("resources/list")["error"]["code"]).to eq(-32_601)
      expect(request("tools/call", {"name" => "nope"})["error"]["code"]).to eq(-32_602)
      expect(server.handle({"id" => 3})[:error][:code]).to eq(-32_600)
      expect(server.handle_line("{nope")[:error][:code]).to eq(-32_700)
    end

    it "answers batches, and rejects params that are not an object" do
      responses = JSON.parse(JSON.generate(server.handle_line(JSON.generate([
        {jsonrpc: "2.0", id: 1, method: "ping"},
        {jsonrpc: "2.0", method: "notifications/initialized"},
        {jsonrpc: "2.0", id: 2, method: "tools/call", params: ["x"]}
      ]))))
      expect(responses.map { |response| response["id"] }).to eq([1, 2])
      expect(responses[1]["error"]["code"]).to eq(-32_602)
      expect(server.handle_line("[]")[:error][:code]).to eq(-32_600)
    end

    it "lists the tools with their input schemas" do
      tools = request("tools/list")["result"]["tools"]
      expect(tools.map { |tool| tool["name"] }).to include("list_missing_translations", "write_translations")
      expect(tools).to all(include("description", "inputSchema"))
    end
  end

  describe "project_info" do
    it "returns the locales and where the files are" do
      expect(call_tool("project_info")).to include(
        "base_locale" => "en",
        "locales" => %w[en es ru],
        "data" => {"read" => ["config/locales/%{locale}.yml"], "write" => ["config/locales/%{locale}.yml"]},
        "missing" => {"en" => 1, "es" => 5, "ru" => 5}
      )
    end

    it "counts the missing keys as list_missing_translations lists them" do
      counts = %w[en es ru].to_h { |locale| [locale, call_tool("list_missing_translations", "locales" => [locale])["total"]] }
      expect(call_tool("project_info")["missing"]).to eq(counts)
    end
  end

  describe "list_missing_translations" do
    it "lists the keys to translate with their source values and variables" do
      items = call_tool("list_missing_translations", "locales" => ["es"])["items"]
      expect(items).to include(
        {"locale" => "es", "key" => "greeting", "type" => "diff", "source_locale" => "en",
         "source_value" => "Hello, %{name}!", "interpolations" => ["%{name}"],
         "usages" => [{"path" => "app/views/index.html.erb", "line_num" => 1, "line" => '<%= t "greeting", name: "x" %>'}]},
        {"locale" => "es", "key" => "apples.one", "type" => "diff", "source_locale" => "en",
         "source_value" => "%{count} apple", "interpolations" => ["%{count}"],
         "usages" => [{"path" => "app/views/index.html.erb", "line_num" => 3, "line" => '<%= t "apples", count: 2 %>'}]}
      )
      used = items.find { |item| item["key"] == "welcome" }
      expect(used).to include("type" => "used", "default" => "Welcome %{user}", "interpolations" => ["%{user}"])
      expect(used["usages"]).to eq([{"path" => "app/views/index.html.erb", "line_num" => 4,
                                     "line" => '<%= t "welcome", default: "Welcome %{user}" %>'}])
    end

    it "lists values equal to the base locale's only when asked for eq_base" do
      TestCodebase.setup("config/locales/es.yml" => {"es" => {"farewell" => "Goodbye"}}.to_yaml)
      expect(call_tool("list_missing_translations", "locales" => ["es"])["items"].map { |item| item["key"] })
        .not_to include("farewell")
      items = call_tool("list_missing_translations", "locales" => ["es"], "types" => ["eq_base"])["items"]
      expect(items).to eq([{"locale" => "es", "key" => "farewell", "type" => "eq_base", "source_locale" => "en",
                            "source_value" => "Goodbye", "interpolations" => [],
                            "usages" => [{"path" => "app/views/index.html.erb", "line_num" => 2,
                                          "line" => '<%= t "farewell" %>'}]}])

      call_tool("write_translations", "locale" => "es", "translations" => {"farewell" => "Adiós"})
      expect(call_tool("list_missing_translations", "types" => ["eq_base"])["items"]).to eq([])
    end

    it "filters by type and pattern, and pages" do
      result = call_tool("list_missing_translations", "types" => ["diff"], "pattern" => "apples.*", "limit" => 3)
      expect(result["total"]).to eq(4)
      expect(result["items"].map { |item| [item["locale"], item["key"]] })
        .to eq([%w[es apples.one], %w[es apples.other], %w[ru apples.one]])
      expect(result["next_offset"]).to eq(3)

      rest = call_tool("list_missing_translations", "types" => ["diff"], "pattern" => "apples.*", "offset" => 3)
      expect(rest["items"].map { |item| item["key"] }).to eq(["apples.other"])
      expect(rest).not_to have_key("next_offset")
    end

    it "lists the plural forms a language lacks" do
      TestCodebase.setup("config/locales/ru.yml" => {"ru" => {"apples" => {"one" => "%{count} яблоко",
                                                                           "other" => "%{count} яблока"}}}.to_yaml)
      item = call_tool("list_missing_translations", "locales" => ["ru"], "types" => ["plural"])["items"]
      expect(item.size).to eq(1)
      item = item.first
      expect(item).to include("key" => "apples", "type" => "plural", "missing_forms" => contain_exactly("few", "many"),
        "base_forms" => {"one" => "%{count} apple", "other" => "%{count} apples"})
    end

    it "keeps a plural item when its forms also equal the base locale's" do
      TestCodebase.setup("config/locales/ru.yml" => {"ru" => {"apples" => {"one" => "%{count} apple",
                                                                           "other" => "%{count} apples"}}}.to_yaml)
      items = call_tool("list_missing_translations", "locales" => ["ru"], "types" => %w[plural eq_base])["items"]
      expect(items.map { |item| [item["key"], item["type"]] })
        .to include(%w[apples plural], %w[apples.one eq_base], %w[apples.other eq_base])
    end

    it "lists the variables of a plural default" do
      TestCodebase.setup("app/views/index.html.erb" =>
        '<%= t "items", count: 1, name: "x", default: {one: "One item for %{name}", other: "%{count} items for %{name}"} %>')
      item = call_tool("list_missing_translations", "locales" => ["en"], "types" => ["used"])["items"].find { |i| i["key"] == "items" }
      expect(item["interpolations"]).to eq(%w[%{count} %{name}])
    end

    it "gives used items the base value and its variables" do
      item = call_tool("list_missing_translations", "locales" => ["es"], "types" => ["used"])["items"].find { |i| i["key"] == "greeting" }
      expect(item).to include("source_locale" => "en", "source_value" => "Hello, %{name}!", "interpolations" => ["%{name}"])
    end

    it "lists diff items of the base locale only when it is asked for by name" do
      TestCodebase.setup("config/locales/es.yml" => {"es" => {"farewell" => "Adiós", "old_only" => "Viejo"}}.to_yaml)
      expect(call_tool("list_missing_translations")["items"].map { |i| [i["locale"], i["key"]] }).not_to include(%w[en old_only])
      expect(call_tool("project_info")["missing"]["en"]).to eq(call_tool("list_missing_translations", "locales" => ["en"])["total"] - 1)
      expect(call_tool("list_missing_translations", "locales" => ["en"])["items"].map { |i| i["key"] }).to include("old_only")
    end

    it "lists a used key the base locale lacks even when another locale has it" do
      TestCodebase.setup("config/locales/es.yml" => {"es" => {"farewell" => "Adiós", "welcome" => "Bienvenido %{user}"}}.to_yaml)
      expect(call_tool("list_missing_translations")["items"].map { |i| [i["locale"], i["key"]] }).to include(%w[en welcome])
      expect(call_tool("project_info")["missing"]["en"]).to eq(call_tool("list_missing_translations", "locales" => ["en"])["total"])
    end

    it "gives plural forms the usages of their group" do
      item = call_tool("list_missing_translations", "locales" => ["es"], "pattern" => "apples.one")["items"].first
      expect(item["usages"].map { |usage| usage["line"] }).to eq(['<%= t "apples", count: 2 %>'])
    end

    it "lists and writes arrays with nil entries, like Rails' month names" do
      TestCodebase.setup("config/locales/en.yml" => {"en" => {"months" => [nil, "Jan", "Feb"]}}.to_yaml)
      item = call_tool("list_missing_translations", "locales" => ["es"], "pattern" => "months")["items"].first
      expect(item).to include("key" => "months", "source_value" => [nil, "Jan", "Feb"])
      result = call_tool("write_translations", "locale" => "es", "translations" => {"months" => [nil, "ene", "feb"]})
      expect(result["written"]).to eq(1)
      expect(locale_file("es")["months"]).to eq([nil, "ene", "feb"])
    end

    it "returns an error for unknown locales and types" do
      expect(tool_error("list_missing_translations", "locales" => ["xx"])).to include("unknown locales: xx")
      expect(tool_error("list_missing_translations", "types" => ["nope"])).to include("invalid types: nope")
    end
  end

  describe "write_translations" do
    it "writes the translations to the locale files" do
      result = call_tool("write_translations", "locale" => "es", "translations" => {
        "greeting" => "¡Hola, %{name}!",
        "welcome" => "Bienvenido %{user}",
        "apples" => {"one" => "%{count} manzana", "other" => "%{count} manzanas"}
      })
      expect(result).to eq("locale" => "es", "written" => 4, "overwritten" => [], "rejected" => [], "warnings" => [])
      expect(locale_file("es")).to eq(
        "farewell" => "Adiós",
        "greeting" => "¡Hola, %{name}!",
        "welcome" => "Bienvenido %{user}",
        "apples" => {"one" => "%{count} manzana", "other" => "%{count} manzanas"}
      )
      expect(call_tool("list_missing_translations", "locales" => ["es"])["items"].map { |item| item["key"] })
        .to eq(["unused_thing"])
    end

    it "rejects translations with other interpolation variables than the base value" do
      result = call_tool("write_translations", "locale" => "es",
        "translations" => {"greeting" => "¡Hola, %{nombre}!", "farewell" => "Hasta luego"})
      expect(result["written"]).to eq(1)
      expect(result["overwritten"]).to eq(["farewell"])
      expect(result["rejected"]).to eq([{"key" => "greeting", "reason" => "the interpolation variables differ from the base locale's",
                                         "expected" => ["%{name}"], "actual" => ["%{nombre}"], "base_value" => "Hello, %{name}!"}])
      expect(locale_file("es")).to eq("farewell" => "Hasta luego")
    end

    it "accepts other interpolation variables for keys in ignore_inconsistent_interpolations" do
      TestCodebase.setup("config/i18n-tasks.yml" => config.merge(ignore_inconsistent_interpolations: ["greeting"]).to_yaml)
      result = call_tool("write_translations", "locale" => "es", "translations" => {"greeting" => "¡Hola!"})
      expect(result).to include("written" => 1, "rejected" => [])
    end

    it "rejects keys that would lose or misplace values" do
      TestCodebase.setup("config/locales/es.yml" => {"es" => {"farewell" => "Adiós",
                                                              "apples" => {"one" => "una", "other" => "varias"}}}.to_yaml)
      result = call_tool("write_translations", "locale" => "es", "translations" => {
        "apples" => "manzanas", "farewell.title" => "Título", "es.greeting" => "¡Hola, %{name}!", "a..b" => "x"
      })
      expect(result["written"]).to eq(0)
      expect(result["rejected"].to_h { |r| [r["key"], r["reason"]] }).to eq(
        "apples" => "the key has nested keys: write those, or plural forms as an object",
        "farewell.title" => "`farewell` has a value of its own in this or the base locale, so it cannot have nested keys",
        "es.greeting" => "the key must not start with the locale: write `greeting`",
        "a..b" => "the key must be a full key such as `users.show.title`"
      )
      expect(locale_file("es")).to eq("farewell" => "Adiós", "apples" => {"one" => "una", "other" => "varias"})
    end

    it "rejects a key under one that has a value in the base locale" do
      result = call_tool("write_translations", "locale" => "es", "translations" => {"greeting.title" => "Hola"})
      expect(result["rejected"].map { |r| r["key"] }).to eq(["greeting.title"])
      expect(locale_file("es")).to eq("farewell" => "Adiós")
    end

    it "rejects arrays that lose interpolation variables" do
      TestCodebase.setup("config/locales/en.yml" => {"en" => {"lines" => ["Hello %{name}", "Bye"]}}.to_yaml)
      result = call_tool("write_translations", "locale" => "es", "translations" => {"lines" => %w[Hola Adiós]})
      expect(result["rejected"].map { |r| [r["key"], r["expected"], r["actual"]] }).to eq([["lines", ["%{name}"], []]])
      result = call_tool("write_translations", "locale" => "es", "translations" => {"lines" => ["Hola %{name}", "Adiós"]})
      expect(result["written"]).to eq(1)
    end

    it "rejects keys with a dot in a segment of the base locale" do
      TestCodebase.setup("config/locales/en.yml" => {"en" => {"d" => {"with.dot" => "Dot %{name}"}}}.to_yaml)
      result = call_tool("write_translations", "locale" => "es", "translations" => {"d.with.dot" => "Punto %{name}"})
      expect(result["rejected"].map { |r| r["reason"] }).to eq(
        ["a segment of this key contains a dot, which write_translations cannot address: edit the file instead"]
      )
    end

    it "rejects keys under a plural group that are not plural forms" do
      result = call_tool("write_translations", "locale" => "es", "translations" => {
        "apples" => {"one" => "una", "others" => "varias"}
      })
      expect(result["rejected"].map { |r| [r["key"], r["reason"]] }).to eq(
        [["apples.others", "`apples` is a plural group: `others` is not a plural form"]]
      )
    end

    it "checks variables against the default: when the key has no base value" do
      result = call_tool("write_translations", "locale" => "es", "translations" => {"welcome" => "Bienvenido"})
      expect(result["rejected"]).to eq([{"key" => "welcome", "reason" => "the interpolation variables differ from the `default:` in the code",
                                         "expected" => ["%{user}"], "actual" => [], "default" => "Welcome %{user}"}])
      expect(call_tool("write_translations", "locale" => "es", "translations" => {"welcome" => "Hola %{user}"})["written"]).to eq(1)
    end

    it "checks the base locale against the default: when it has no value" do
      result = call_tool("write_translations", "locale" => "en", "translations" => {"welcome" => "Welcome %{username}"})
      expect(result["rejected"].map { |r| [r["key"], r["expected"], r["actual"]] }).to eq([["welcome", ["%{user}"], ["%{username}"]]])
      expect(call_tool("write_translations", "locale" => "en", "translations" => {"greeting" => "Hi %{other}"})["written"]).to eq(1)
    end

    it "rejects values whose shape differs from the base value" do
      TestCodebase.setup("config/locales/en.yml" => {"en" => {"days" => %w[Sun Mon], "farewell" => "Goodbye"}}.to_yaml)
      result = call_tool("write_translations", "locale" => "es", "translations" => {
        "days" => "dom, lun", "farewell" => ["Adiós"], "empty" => []
      })
      expect(result["rejected"].to_h { |r| [r["key"], r["reason"]] }).to eq(
        "days" => "the base value is an array: write an array of strings",
        "farewell" => "the base value is a string: write a string",
        "empty" => "the value must not be an empty array"
      )
    end

    it "rejects keys of one write that would overwrite each other" do
      result = call_tool("write_translations", "locale" => "es", "translations" => {
        "a" => "x", "a.b" => "y", "apples" => {"one" => "una"}, "apples.one" => "otra", "greeting" => "¡Hola, %{name}!"
      })
      expect(result["written"]).to eq(1)
      expect(result["rejected"].map { |r| r["key"] }).to contain_exactly("a", "a.b", "apples.one", "apples.one")
      expect(locale_file("es")).to eq("farewell" => "Adiós", "greeting" => "¡Hola, %{name}!")
    end

    it "rejects text for a value that is not text" do
      TestCodebase.setup("config/locales/en.yml" => {"en" => {"number" => {"significant" => false, "precision" => 3}}}.to_yaml)
      expect(call_tool("list_missing_translations", "locales" => ["es"], "pattern" => "number.*")["items"]).to eq([])
      result = call_tool("write_translations", "locale" => "es", "translations" => {"number.significant" => "false"})
      expect(result["rejected"].map { |r| r["reason"] }).to eq(["the base value is not text: copy it with `i18n-tasks add-missing`"])
    end

    it "checks keys named like plural forms that are not in a plural group" do
      TestCodebase.setup("config/locales/en.yml" => {"en" => {"filters" => {"other" => "Other %{name}", "mine" => "Mine"}}}.to_yaml)
      result = call_tool("write_translations", "locale" => "es", "translations" => {"filters.other" => "Otro"})
      expect(result["rejected"].map { |r| r["key"] }).to eq(["filters.other"])
    end

    it "warns about plural forms whose variables do not fit the base locale" do
      result = call_tool("write_translations", "locale" => "ru", "translations" => {
        "apples" => {"one" => "%{count} яблоко", "few" => "%{count} яблока", "many" => "яблок", "other" => "%{count} яблока"}
      })
      expect(result["written"]).to eq(4)
      expect(result["warnings"].map { |warning| warning["key"] }).to eq(["apples.many"])
      expect(result["warnings"][0]["base_value"]).to eq("one" => "%{count} apple", "other" => "%{count} apples")
    end

    it "says which arguments are required when they are left out" do
      expect(tool_error("write_translations", "translations" => {})).to include("locale is required, one of: en, es")
      expect(tool_error("write_translations", "locale" => "", "translations" => {})).to include("locale is required")
      expect(tool_error("write_translations", "locale" => "es")).to include("translations is required")
    end

    it "returns an error for an unknown locale, and rejects values that are not strings" do
      expect(tool_error("write_translations", "locale" => "xx", "translations" => {})).to include("unknown locale")
      result = call_tool("write_translations", "locale" => "es", "translations" => {"farewell" => 1})
      expect(result["rejected"].map { |r| r["key"] }).to eq(["farewell"])
    end
  end

  describe "get_translations" do
    it "returns the values of keys by locale" do
      result = call_tool("get_translations", "keys" => ["farewell"], "pattern" => "greet*", "locales" => %w[en es])
      expect(result["translations"]).to eq([
        {"key" => "farewell", "values" => {"en" => "Goodbye", "es" => "Adiós"}},
        {"key" => "greeting", "values" => {"en" => "Hello, %{name}!", "es" => nil}}
      ])
    end

    it "returns no translations for a pattern that matches no keys" do
      expect(call_tool("get_translations", "pattern" => "nothing.*")["translations"]).to eq([])
      expect(tool_error("get_translations")).to include("pass keys or a pattern")
    end
  end

  describe "find_key_usages and check_interpolations" do
    it "returns where keys are used" do
      keys = call_tool("find_key_usages", "pattern" => "farewell")["keys"]
      expect(keys).to eq([{"key" => "farewell", "usages" => [
        {"path" => "app/views/index.html.erb", "line_num" => 2, "line" => '<%= t "farewell" %>'}
      ]}])
    end

    it "returns the inconsistent interpolations" do
      TestCodebase.setup("config/locales/es.yml" => {"es" => {"greeting" => "¡Hola, %{nombre}!"}}.to_yaml)
      expect(call_tool("check_interpolations")["items"]).to eq([
        {"locale" => "es", "key" => "greeting", "value" => "¡Hola, %{nombre}!", "base_value" => "Hello, %{name}!"}
      ])
    end
  end

  describe "prompts" do
    it "offers a prompt to translate the missing keys" do
      expect(request("prompts/list")["result"]["prompts"].map { |prompt| prompt["name"] }).to eq(["translate_missing"])
      text = request("prompts/get", {"name" => "translate_missing", "arguments" => {"locales" => "es ru"}})
        .dig("result", "messages", 0, "content", "text")
      expect(text).to include("for the locales es, ru", '{"locales":["es","ru"]}', "write_translations")
    end
  end

  describe "invalid UTF-8" do
    it "answers instead of stopping" do
      output = StringIO.new
      input = StringIO.new("{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"x\xFF\"}\n{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"ping\"}\n".b)
      I18n::Tasks::MCP::Server.new(task_factory: -> { I18n::Tasks::BaseTask.new }, input: input, output: output).run
      expect(output.string.lines.map { |line| JSON.parse(line)["id"] }).to eq([1, 2])
    end

    it "returns a tool error when the config has a syntax error" do
      server = I18n::Tasks::MCP::Server.new(task_factory: -> { fail SyntaxError, "config/i18n-tasks.yml: bad" })
      result = server.handle({"jsonrpc" => "2.0", "id" => 1, "method" => "tools/call",
                              "params" => {"name" => "project_info", "arguments" => {}}})[:result]
      expect(result[:isError]).to be(true)
      expect(result[:content][0][:text]).to eq("SyntaxError: config/i18n-tasks.yml: bad")
    end

    it "answers a request whose id cannot be written back, and keeps running" do
      output = StringIO.new
      input = StringIO.new("{\"jsonrpc\":\"2.0\",\"id\":1e400,\"method\":\"ping\"}\n{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"ping\"}\n")
      I18n::Tasks::MCP::Server.new(task_factory: -> { I18n::Tasks::BaseTask.new }, input: input, output: output).run
      expect(output.string.lines.map { |line| JSON.parse(line)["id"] }).to eq([nil, 2])
    end

    it "answers the other requests of a batch when one id cannot be written back" do
      output = StringIO.new
      input = StringIO.new("[{\"jsonrpc\":\"2.0\",\"id\":1e400,\"method\":\"ping\"},{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"ping\"}]\n")
      I18n::Tasks::MCP::Server.new(task_factory: -> { I18n::Tasks::BaseTask.new }, input: input, output: output).run
      responses = JSON.parse(output.string)
      expect(responses.map { |response| response["id"] }).to eq([nil, 2])
      expect(responses[0]["error"]["code"]).to eq(I18n::Tasks::MCP::Server::INVALID_REQUEST)
      expect(responses[1]["result"]).to eq({})
    end
  end

  describe "the mcp command" do
    it "serves requests from stdin until it closes, writing only JSON-RPC to stdout" do
      input = [
        {jsonrpc: "2.0", id: 1, method: "initialize", params: {protocolVersion: "2025-06-18"}},
        {jsonrpc: "2.0", method: "notifications/initialized"},
        {jsonrpc: "2.0", id: 2, method: "tools/call", params: {name: "write_translations",
                                                               arguments: {locale: "ru", translations: {greeting: "Привет, %{name}!"}}}}
      ].map { |message| "#{JSON.generate(message)}\n" }.join
      stdin = $stdin
      begin
        $stdin = StringIO.new(input.b)
        out = TestCodebase.run_cmd("mcp")
      ensure
        $stdin = stdin
      end
      responses = out.lines.map { |line| JSON.parse(line) }
      expect(responses.map { |response| response["id"] }).to eq([1, 2])
      expect(responses[1].dig("result", "structuredContent", "written")).to eq(1)
      expect(locale_file("ru")).to include("greeting" => "Привет, %{name}!")
    end
  end
end
