# frozen_string_literal: true

require "spec_helper"

RSpec.describe "PatternWithScopeScanner" do
  def stub_source(scanner, source)
    allow(scanner).to receive(:traverse_files) { |&block| [block.call("test")] }
    allow(scanner).to receive(:read_file) { source }
  end

  describe "match_to_key" do
    let(:scanner) do
      I18n::Tasks::Scanners::PatternWithScopeScanner.new
    end

    it "matches a literal scope" do
      stub_source scanner, '= t :key, scope: "scope"'
      expect(scanner.keys.map(&:key)).to eq(["scope.key"])

      stub_source scanner, "= t :key, scope: :scope"
      expect(scanner.keys.map(&:key)).to eq(["scope.key"])

      stub_source scanner, "= t :key, :scope => :scope"
      expect(scanner.keys.map(&:key)).to eq(["scope.key"])

      stub_source scanner, '= t :key, :scope => :scope, default: "Default"'
      expect(scanner.keys.map(&:key)).to eq(["scope.key"])
    end

    # rubocop:disable Lint/InterpolationCheck
    it "matches a literal scope with a variable" do
      stub_source scanner, '= t key, scope: "scope"'
      expect(scanner.keys.map(&:key)).to eq(['scope.#{key}'])
    end

    it "matches a literal scope with an instance variable" do
      stub_source scanner, '= t @key, scope: "scope"'
      expect(scanner.keys.map(&:key)).to eq(['scope.#{@key}'])

      stub_source scanner, '= t @key.m, scope: "scope"'
      expect(scanner.keys.map(&:key)).to eq(['scope.#{@key.m}'])
    end
    # rubocop:enable Lint/InterpolationCheck

    it "matches an array of literals scope" do
      stub_source scanner, "= t :key, :scope => [:a, :b]"
      expect(scanner.keys.map(&:key)).to eq(["a.b.key"])
    end

    it "does not match anything else" do
      stub_source scanner, "= t :key, scope: a"
      expect(scanner.keys.map(&:key)).to eq([])

      stub_source scanner, "= t :key, scope: []"
      expect(scanner.keys.map(&:key)).to eq([])

      stub_source scanner, "= t :key, scope: [a]"
      expect(scanner.keys.map(&:key)).to eq([])

      stub_source scanner, "= t :key, scope: [:x, [:y]]"
      expect(scanner.keys.map(&:key)).to eq([])

      stub_source scanner, "= t :key, scope: (a)"
      expect(scanner.keys.map(&:key)).to eq([])

      stub_source scanner, "= t key, scope: (a)"
      expect(scanner.keys.map(&:key)).to eq([])

      stub_source scanner, "= t key"
      expect(scanner.keys.map(&:key)).to eq([])
    end

    it "matches only the scope argument" do
      stub_source scanner, "= t :key, :scope => [:a, :b] :c"
      expect(scanner.keys.map(&:key)).to eq(["a.b.key"])

      stub_source scanner, "= t :key, :scope => [:a, :b], :c"
      expect(scanner.keys.map(&:key)).to eq(["a.b.key"])
    end

    it "matches a scope in a JavaScript options object" do
      stub_source scanner, 'I18n.t("name", { scope: "user" })'
      expect(scanner.keys.map(&:key)).to eq(["user.name"])

      stub_source scanner, "I18n.t('name', {scope: ['a', 'b']})"
      expect(scanner.keys.map(&:key)).to eq(["a.b.name"])

      # Pins current behaviour: an options object without a leading scope gives the bare key.
      stub_source scanner, "I18n.t('name', { defaultValue: 'x' })"
      expect(scanner.keys.map(&:key)).to eq(["name"])
    end

    it "matches a scope on the line after the options object opens" do
      ["I18n.t('name', {\n  scope: 'user'\n})", "I18n.t('name', {\r\n  scope: 'user'\r\n})",
        "I18n.t('name', {\n\tscope: 'user'\t\n})"].each do |source|
        stub_source scanner, source
        expect(scanner.keys.map(&:key)).to eq(["user.name"]), source.inspect
      end
    end

    # i18next and vue-i18n read `scope` in an options object as an interpolation variable.
    it "reads an options object scope only on calls with an I18n receiver" do
      stub_source scanner, '$t("p.perm", { scope: "admin" }); t("o.desc", { scope: name }); myI18n.t("m.n", { scope: "a" })'
      expect(scanner.keys.map(&:key)).to eq(%w[p.perm o.desc m.n])

      stub_source scanner, 'window.I18n.t("name", { scope: "user" })'
      expect(scanner.keys.map(&:key)).to eq(["user.name"])
    end

    it "skips a call whose options object has a scope that is not a literal" do
      # Like `scope: section` without braces: the key cannot be known, so it is not reported as the bare key.
      ["I18n.t('name', { scope: section })", "I18n.t('name', { scope: this.ns })",
        "I18n.t('name', { scope: `a.${b}` })"].each do |source|
        stub_source scanner, source
        expect(scanner.keys.map(&:key)).to eq([]), source
      end
    end

    it "matches a scope before a closing brace" do
      stub_source scanner, "- items.each { |x| t :name, scope: :a }"
      expect(scanner.keys.map(&:key)).to eq(["a.name"])

      stub_source scanner, '%p Hi #{t :name, scope: :a}' # rubocop:disable Lint/InterpolationCheck
      expect(scanner.keys.map(&:key)).to eq(["a.name"])
    end

    it "finds a translate call inside a scope" do
      stub_source scanner, "I18n.t('x.a', { scope: t('y.b') })"
      expect(scanner.keys.map(&:key)).to eq(["y.b"])

      stub_source scanner, "= t 'x.a', scope: t('y.b')"
      expect(scanner.keys.map(&:key)).to eq(["y.b"])
    end

    it "matches a scope followed by a carriage return" do
      stub_source scanner, "= t :a, scope: :b\r\n"
      expect(scanner.keys.map(&:key)).to eq(["b.a"])
    end

    # Guards the README's `search.translate_call` example for i18n-js.
    it "finds i18n-js calls with the translate_call from the README" do
      readme = File.read(File.expand_path("../../README.md", __dir__), encoding: "UTF-8")
      translate_call = readme[/^  translate_call: (.+)$/, 1]
      scanner = I18n::Tasks::Scanners::PatternWithScopeScanner.new(config: {translate_call: translate_call})
      stub_source scanner, <<~JS
        i18n.t("a"); i18n.translate("b"); window.I18n.t("c"); i18n.t("name", { scope: "user" });
        myI18n.t("d"); myi18n.t("x"); my_i18n.t("y"); foo.t("z");
      JS
      # Keeps every match of the default, e.g. myI18n.t, and adds the lowercase i18n receiver only.
      expect(scanner.keys.map(&:key)).to eq(%w[a b c user.name d])
    end

    it "matches nested calls" do
      stub_source scanner, "= t :key, scope: :a, name: t(:key, scope: :b)"
      expect(scanner.keys.map(&:key)).to eq(%w[a.key b.key])

      stub_source scanner, "= t :key, scope: [:a, :a], name: t(:key, scope: :b)"
      expect(scanner.keys.map(&:key)).to eq(%w[a.a.key b.key])
    end
  end
end
