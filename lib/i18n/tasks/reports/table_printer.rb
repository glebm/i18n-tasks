# frozen_string_literal: true

require "strscan"
require "unicode/display_width"

module I18n
  module Tasks
    module Reports
      # Prints a table in the style of terminal-table, one row at a time.
      #
      # terminal-table builds the whole table as one string, with every row padded to the widest cell in its column.
      # With many keys and one long translation, that string grows to hundreds of megabytes.
      # This printer caps the width of the last column, truncating longer lines with "…", and writes each row as soon
      # as it is rendered. Tables whose cells fit under the cap look exactly as terminal-table prints them.
      class TablePrinter
        # The most display columns the last column may take up.
        MAX_LAST_COLUMN_WIDTH = 100
        ELLIPSIS = "…"
        ANSI_RESET = "\e[0m"
        # Matches the escape sequences that Terminal::Table::Util.ansi_escape removes.
        ANSI_ESCAPE = /\e(?:[\[()][;?0-9]*[0-9A-Za-z]|\]8;[^\a\e]*(?:\a|\e\\))|[\x03\x1a]/
        # Write this much text at a time.
        BUFFER_SIZE = 64 * 1024

        # @param headings [Array<String>]
        # @param rows [Enumerable<Array<String, Hash>>] cells are strings, or hashes with :value and :alignment.
        #   Iterated twice: once to measure the columns, and once to print. Pass a lazy enumerator to format the rows
        #   as they are printed instead of keeping every formatted row in memory.
        # @param max_last_column_width [Integer]
        def initialize(headings:, rows:, max_last_column_width: MAX_LAST_COLUMN_WIDTH)
          @headings = headings.map { |cell| Cell.new(cell) }
          @rows = rows
          @max_last_column_width = max_last_column_width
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
          widths[-1] = @max_last_column_width if widths[-1] > @max_last_column_width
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
            line_width = TablePrinter.display_width(line)
            if line_width > width
              line = TablePrinter.truncate(line, width)
              line_width = TablePrinter.display_width(line)
            end
            pad = width - line_width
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

          # Cut text to at most width display columns, ending with an ellipsis.
          # ANSI escape sequences are kept, and closed with a reset if there were any.
          def truncate(text, width)
            budget = width - 1
            scanner = StringScanner.new(text)
            out = +""
            used = 0
            escaped = false
            until scanner.eos?
              if (escape = scanner.scan(ANSI_ESCAPE))
                out << escape
                escaped = true
                next
              end
              grapheme = scanner.scan(/\X/)
              grapheme_width = Unicode::DisplayWidth.of(grapheme)
              break if used + grapheme_width > budget

              out << grapheme
              used += grapheme_width
            end
            out << ELLIPSIS
            out << ANSI_RESET if escaped
            out
          end
        end
      end
    end
  end
end
