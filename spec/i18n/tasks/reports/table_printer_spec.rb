# frozen_string_literal: true

require "spec_helper"
require "stringio"
require "terminal-table"
require "i18n/tasks/reports/table_printer"

RSpec.describe I18n::Tasks::Reports::TablePrinter do
  def print_table(headings, rows)
    io = StringIO.new
    described_class.new(headings:, rows:).print(io)
    io.string
  end

  def terminal_table(headings, rows)
    "#{Terminal::Table.new(headings:, rows:)}\n"
  end

  let(:headings) { [Rainbow("Locale").cyan.bright, Rainbow("Key").cyan.bright, "Value"] }
  let(:rows) do
    [
      [{value: Rainbow("en").cyan, alignment: :center}, Rainbow("hello").cyan, "Hello"],
      [{value: Rainbow("all").cyan, alignment: :center}, Rainbow("a.b").cyan, ""],
      [{value: Rainbow("es").cyan, alignment: :center}, Rainbow("multi").cyan, "First line\nsecond line"],
      [{value: Rainbow("ja").cyan, alignment: :center}, Rainbow("wide").cyan, "日本語のテキスト 🎉 emoji"],
      [{value: Rainbow("en").cyan, alignment: :center},
        "  #{Rainbow("ref").yellow}#{Rainbow(".x").cyan}\n#{Rainbow("⮕").yellow.bright} #{Rainbow("target").yellow.bright}",
        "#{Rainbow("⮕ ").yellow.bright}#{Rainbow(:other).yellow}"]
    ]
  end

  it "prints the same text as terminal-table when the cells fit" do
    expect(print_table(headings, rows)).to eq(terminal_table(headings, rows))
  end

  it "prints the same text as terminal-table with colors" do
    Rainbow.enabled = true
    expect(print_table(headings, rows)).to eq(terminal_table(headings, rows))
  ensure
    Rainbow.enabled = false
  end

  it "prints the same text as terminal-table with a long value" do
    long_rows = rows + [["en", "long", "x" * 300]]
    expect(print_table(headings, long_rows)).to eq(terminal_table(headings, long_rows))
  end

  it "writes a large table in chunks" do
    many_rows = Array.new(5_000) { |i| ["en", "key.#{i}", "value #{i}"] }
    io = StringIO.new
    expect(io).to receive(:write).at_least(:twice).and_call_original
    described_class.new(headings: %w[Locale Key Value], rows: many_rows).print(io)
    expect(io.string).to eq(terminal_table(%w[Locale Key Value], many_rows))
  end
end
