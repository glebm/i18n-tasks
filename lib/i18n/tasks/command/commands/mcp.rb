# frozen_string_literal: true

module I18n::Tasks
  module Command
    module Commands
      module Mcp
        include Command::Collection

        cmd :mcp, desc: t("i18n_tasks.cmd.desc.mcp")

        def mcp(_opt = {})
          require "i18n/tasks/mcp/server"
          I18n::Tasks::MCP::Server.new(task_factory: -> { i18n.reload }).run
          nil
        end
      end
    end
  end
end
