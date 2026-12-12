# frozen_string_literal: true

module I18n::Tasks
  module Command
    module Commands
      module Mcp
        include Command::Collection

        cmd :mcp, desc: t("i18n_tasks.cmd.desc.mcp")

        def mcp(_opt = {})
          require "i18n/tasks/mcp/server"
          # The protocol owns stdout: anything else written there, e.g. by a custom scanner, goes to stderr.
          output = $stdout
          $stdout = $stderr
          I18n::Tasks::MCP::Server.new(task_factory: -> { i18n.reload }, output: output).run
          nil
        ensure
          $stdout = output if output
        end
      end
    end
  end
end
