# frozen_string_literal: true

require "json"
require "i18n/tasks/version"
require "i18n/tasks/mcp/tools"
require "i18n/tasks/mcp/prompts"

module I18n::Tasks
  module MCP
    # A Model Context Protocol server over stdio: JSON-RPC 2.0 messages, one per line.
    # See https://modelcontextprotocol.io/specification
    #
    # It needs no gem: an agent such as Claude Code starts it with `i18n-tasks mcp` and calls its tools.
    class Server
      PROTOCOL_VERSIONS = %w[2025-11-25 2025-06-18 2025-03-26 2024-11-05].freeze

      PARSE_ERROR = -32_700
      INVALID_REQUEST = -32_600
      METHOD_NOT_FOUND = -32_601
      INVALID_PARAMS = -32_602
      INTERNAL_ERROR = -32_603

      INSTRUCTIONS = <<~TEXT
        i18n-tasks manages the translations of this project. It finds the keys to translate, writes translations
        to the right locale files, and checks them. You translate: there is no translation service to call.
        To translate, call `list_missing_translations`, translate each item, and save them with `write_translations`.
        Saved keys leave the missing list, so list again from the start after saving instead of paging with an offset.
        #{TRANSLATION_RULES}
      TEXT

      # @param task_factory [#call] returns a new {I18n::Tasks::BaseTask}
      def initialize(task_factory:, input: $stdin, output: $stdout)
        @tools = Tools.new(task_factory)
        @prompts = Prompts.new
        @input = input
        @output = output
      end

      def run
        @output.sync = true
        # Messages are UTF-8, whatever the locale of the process
        @input.set_encoding(Encoding::UTF_8)
        @input.each_line do |line|
          # Invalid bytes would make the responses that echo them impossible to encode
          line = line.scrub
          next if line.strip.empty?

          response = handle_line(line)
          write(response) if response
        end
      end

      # @return [Hash, Array, nil] the response, nil for a notification
      def handle_line(line)
        message = begin
          JSON.parse(line)
        rescue JSON::ParserError => e
          return error_response(nil, PARSE_ERROR, "Parse error: #{e.message}")
        end
        return handle(message) unless message.is_a?(Array)

        # A batch, which protocol version 2025-03-26 allows
        return error_response(nil, INVALID_REQUEST, "Invalid request: empty batch") if message.empty?

        message.filter_map { |item| handle(item) }.presence
      end

      # @return [Hash, nil] the response, nil for a notification
      def handle(message)
        unless message.is_a?(Hash) && message["jsonrpc"] == "2.0" && message["method"].is_a?(String)
          # A response to a request of ours: we send none, so there is nothing to do.
          return if message.is_a?(Hash) && message.key?("id") && (message.key?("result") || message.key?("error"))

          return error_response(message.is_a?(Hash) ? message["id"] : nil, INVALID_REQUEST, "Invalid request")
        end
        return unless message.key?("id")

        id = message["id"]
        params = message["params"] || {}
        fail RequestError.new(INVALID_PARAMS, "params must be an object") unless params.is_a?(Hash)

        result = dispatch(message["method"], params)
        {jsonrpc: "2.0", id: id, result: result}
      rescue RequestError => e
        error_response(id, e.code, e.message)
      rescue StandardError, ScriptError => e
        error_response(id, INTERNAL_ERROR, "#{e.class}: #{e.message}")
      end

      private

      class RequestError < StandardError
        attr_reader :code

        def initialize(code, message)
          @code = code
          super(message)
        end
      end

      def dispatch(method, params)
        case method
        when "initialize" then initialize_result(params)
        when "ping" then {}
        when "tools/list" then {tools: @tools.definitions}
        when "tools/call" then call_tool(params)
        when "prompts/list" then {prompts: @prompts.definitions}
        when "prompts/get" then get_prompt(params)
        else fail RequestError.new(METHOD_NOT_FOUND, "Method not found: #{method}")
        end
      end

      def initialize_result(params)
        requested = params["protocolVersion"]
        {
          protocolVersion: PROTOCOL_VERSIONS.include?(requested) ? requested : PROTOCOL_VERSIONS.first,
          capabilities: {tools: {listChanged: false}, prompts: {listChanged: false}},
          serverInfo: {name: "i18n-tasks", title: "i18n-tasks", version: I18n::Tasks::VERSION},
          instructions: INSTRUCTIONS
        }
      end

      def call_tool(params)
        name = params["name"]
        fail RequestError.new(INVALID_PARAMS, "Unknown tool: #{name}") unless @tools.tool?(name)

        arguments = params["arguments"] || {}
        fail RequestError.new(INVALID_PARAMS, "arguments must be an object") unless arguments.is_a?(Hash)

        begin
          result = @tools.call(name, arguments)
          text = JSON.generate(result)
        rescue CommandError, ArgumentError => e
          # Errors in the arguments go back to the agent, which can correct them
          return tool_error(e.message)
        rescue StandardError, ScriptError => e
          # ScriptError: each call reads the config again, which can fail with a SyntaxError or LoadError
          return tool_error("#{e.class}: #{e.message}")
        end
        {content: [{type: "text", text: text}], structuredContent: result, isError: false}
      end

      def tool_error(message)
        {content: [{type: "text", text: message}], isError: true}
      end

      def get_prompt(params)
        arguments = params["arguments"] || {}
        fail RequestError.new(INVALID_PARAMS, "arguments must be an object") unless arguments.is_a?(Hash)

        @prompts.get(params["name"], arguments) ||
          fail(RequestError.new(INVALID_PARAMS, "Unknown prompt: #{params["name"]}"))
      end

      def error_response(id, code, message)
        {jsonrpc: "2.0", id: id, error: {code: code, message: message}}
      end

      def write(message)
        @output.write("#{encode(message)}\n")
      end

      # A response that cannot be written, e.g. for an id such as 1e400 (parsed as Infinity), becomes an error.
      # In a batch, only that response does: the others are written as they are.
      def encode(message)
        JSON.generate(message)
      rescue JSON::GeneratorError => e
        return "[#{message.map { |response| encode(response) } * ","}]" if message.is_a?(Array)

        error = error_response(message[:id], INVALID_REQUEST, "Invalid request: #{e.message}")
        begin
          JSON.generate(error)
        rescue JSON::GeneratorError
          JSON.generate(error.merge(id: nil))
        end
      end
    end
  end
end
