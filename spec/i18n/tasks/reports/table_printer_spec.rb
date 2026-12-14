# frozen_string_literal: true

require "spec_helper"
require "stringio"
require "terminal-table"
require "i18n/tasks/reports/table_printer"

RSpec.describe I18n::Tasks::Reports::TablePrinter do
  def print_table(headings, rows, **options)
    io = StringIO.new
    described_class.new(headings:, rows:, **options).print(io)
    io.string
  end

  def terminal_table(headings, rows)
    "#{Terminal::Table.new(headings:, rows:)}\n"
  end

  def strip_ansi(text)
    text.gsub(described_class::ANSI_ESCAPE, "")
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

  it "cuts lines of the last column that are wider than the cap" do
    out = print_table(%w[Locale Key Value], [["en", "long", "x" * 30], ["en", "multi", "short\n#{"y" * 30}"]],
      max_last_column_width: 10)
    expect(out).to eq(<<~TABLE)
      +--------+-------+------------+
      | Locale | Key   | Value      |
      +--------+-------+------------+
      | en     | long  | xxxxxxxxx… |
      | en     | multi | short      |
      |        |       | yyyyyyyyy… |
      +--------+-------+------------+
    TABLE
  end

  it "counts wide characters and keeps colors when cutting" do
    Rainbow.enabled = true
    out = print_table(%w[Key Value], [["k", Rainbow("日本語のテキスト").yellow]], max_last_column_width: 8)
    value_line = out.lines[3]
    expect(strip_ansi(value_line)).to eq("| k   | 日本語…  |\n")
    expect(value_line).to end_with("…\e[0m  |\n")
  ensure
    Rainbow.enabled = false
  end

  it "does not cut the other columns" do
    out = print_table(%w[Key Value], [["k" * 20, "v"]], max_last_column_width: 5)
    expect(out.lines[3]).to eq("| #{"k" * 20} | v     |\n")
  end
end
