# frozen_string_literal: true

module I18n::Tasks
  module Command
    module Commands
      module Mcp
        include Command::Collection

        cmd :mcp, desc: t("i18n_tasks.cmd.desc.mcp")

        def mcp(_opt = {})
          require "i18n/tasks/mcp/server"
          # The protocol owns stdout: anything else written there, e.g. by a custom scanner or a program it runs,
          # goes to stderr. When stdout is the process's, its file descriptor is redirected too.
          stdout = $stdout
          if stdout.is_a?(IO) && stdout.fileno == 1
            output = stdout.dup
            stdout.reopen($stderr)
          else
            output = stdout
            $stdout = $stderr
          end
          I18n::Tasks::MCP::Server.new(task_factory: -> { i18n.reload }, output: output).run
          nil
        ensure
          if output.nil?
            # Failed before redirecting: nothing to restore
          elsif output.equal?(stdout)
            $stdout = stdout
          elsif output
            stdout.reopen(output)
            output.close
          end
        end
      end
    end
  end
end
