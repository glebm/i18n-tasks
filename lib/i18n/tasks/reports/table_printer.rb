# frozen_string_literal: true

require "unicode/display_width"

module I18n
  module Tasks
    module Reports
      # Prints a table in the style of terminal-table, one row at a time.
      #
      # terminal-table builds the whole table as one string, with every row padded to the widest cell in its column.
      # With many keys and one long translation, that string grows to hundreds of megabytes.
      # This printer prints the same text, but writes the rows in chunks as it renders them.
      class TablePrinter
        # Matches the escape sequences that Terminal::Table::Util.ansi_escape removes.
        ANSI_ESCAPE = /\e(?:[\[()][;?0-9]*[0-9A-Za-z]|\]8;[^\a\e]*(?:\a|\e\\))|[\x03\x1a]/
        # Write this much text at a time.
        BUFFER_SIZE = 64 * 1024

        # @param headings [Array<String>]
        # @param rows [Enumerable<Array<String, Hash>>] cells are strings, or hashes with :value and :alignment.
        #   Iterated twice: once to measure the columns, and once to print. Pass a lazy enumerator to format the rows
        #   as they are printed instead of keeping every formatted row in memory.
        def initialize(headings:, rows:)
          @headings = headings.map { |cell| Cell.new(cell) }
          @rows = rows
        end

        # @param io [IO]
        def print(io = $stdout)
          widths = column_widths
          separator = "+#{widths.map { |w| "-" * (w + 2) }.join("+")}+\n"
          buffer = +""
          buffer << separator << render_row(@headings, widths) << separator
          @rows.each do |row|
            buffer << render_row(row.map { |cell| Cell.new(cell) }, widths)
            next if buffer.bytesize < BUFFER_SIZE

            io.write(buffer)
            buffer = +""
          end
          buffer << separator
          io.write(buffer)
          nil
        end

        private

        def column_widths
          widths = @headings.map(&:width)
          @rows.each do |row|
            row.each_with_index do |cell, i|
              w = Cell.new(cell).width
              widths[i] = w if w > widths[i]
            end
          end
          widths
        end

        def render_row(cells, widths)
          height = cells.map { |cell| cell.lines.size }.max
          height = 1 if height.zero?
          out = +""
          height.times do |line_index|
            line = +"|"
            cells.each_with_index do |cell, i|
              line << " " << cell.render(line_index, widths[i]) << " |"
            end
            out << line.rstrip << "\n"
          end
          out
        end

        # A table cell: its text split into lines, and how to align it.
        class Cell
          attr_reader :lines

          def initialize(cell)
            value, @alignment = cell.is_a?(Hash) ? cell.values_at(:value, :alignment) : [cell, :left]
            @alignment ||= :left
            @lines = value.to_s.encode("utf-8", invalid: :replace).split("\n")
          end

          def width
            @lines.map { |line| TablePrinter.display_width(line) }.max || 0
          end

          def render(line_index, width)
            line = @lines[line_index] || ""
            pad = width - TablePrinter.display_width(line)
            case @alignment
            when :center
              left = pad / 2
              (" " * left) << line << (" " * (pad - left))
            when :right
              (" " * pad) << line
            else
              line + (" " * pad)
            end
          end
        end

        class << self
          def display_width(text)
            Unicode::DisplayWidth.of(text.gsub(ANSI_ESCAPE, ""))
          end
        end
      end
    end
  end
end
