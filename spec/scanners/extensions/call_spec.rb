# frozen_string_literal: true

require "spec_helper"

RSpec.describe I18n::Tasks::Scanners::Extensions::Call do
  def call(source)
    described_class.new(Prism.parse(source).value.statements.body.last)
  end

  it "gives the name of the method" do
    expect(call("page_title('a')").name).to eq(:page_title)
  end

  it "reads literal arguments as values, and others as nil in their place" do
    call = call(%{foo("a", :b, 1, User, x, "c.\#{x}", [:d, x], scope: [:e, x], "count" => 2, model: User, x => 1, **rest)})
    expect(call.arguments).to eq(["a", "b", 1, nil, nil, nil, ["d", nil]])
    expect(call.keywords).to eq("scope" => ["e", nil], "count" => 2, "model" => nil)
  end

  it "reads interpolated values as their source with strict: false" do
    call = call(%{foo("a.\#{x}", key: :"b.\#{x}")})
    expect(call.arguments(strict: false)).to eq(["a.\#{x}"])
    expect(call.keywords(strict: false)).to eq("key" => "b.\#{x}")
  end

  it "has no arguments for a call without any" do
    call = call("foo()")
    expect([call.arguments, call.keywords, call.argument(0), call.argument(:a)]).to eq([[], {}, nil, nil])
  end

  it "does not share the values it reads, so that an extension can change them" do
    call = call("foo(:a, b: 1)")
    call.arguments.clear
    call.keywords.clear
    expect([call.arguments, call.keywords]).to eq([%w[a], {"b" => 1}])
  end

  it "gives arguments that are not literals by position or name" do
    call = call("model = 1\nfoo(User, :role, klass: Admin::User, 'name' => ::Shop, model:)")
    names = [0, :klass, "name", 1, 2, :other].map { |position| call.argument(position)&.constant_name }
    expect(names).to eq(["User", "Admin::User", "::Shop", nil, nil, nil])
    expect(call.argument(1)).not_to be_nil
    expect([call.argument(2), call.argument(:other)]).to eq([nil, nil])
    expect(call.argument(:model)).not_to be_nil
  end

  it "uses the last of repeated keyword arguments, as Ruby does" do
    call = call("foo(a: User, a: Admin)")
    expect(call.argument(:a).constant_name).to eq("Admin")
  end

  it "tells whether the call may pass arguments it does not show" do
    unknown = ["foo(*args)", "foo('a', **options)", "foo(x => 1)", %(foo("a\#{x}": 1)), "def bar(...) = foo(...)"]
    known = ["foo", "foo(x, options)", "foo(a: x, 'b' => 1)", "foo({x => 1})", "foo(&block)"]
    calls = (unknown + known).map do |source|
      node = Prism.parse(source).value.statements.body.last
      described_class.new(node.is_a?(Prism::DefNode) ? node.body.body.first : node)
    end
    expect(calls.map(&:unknown_arguments?)).to eq([true] * unknown.size + [false] * known.size)
  end

  describe "the value of an argument" do
    def value(source) = call("foo(#{source})").argument(0).value

    it "is the literal as Ruby has it" do
      sources = [":saved", "'Saved!'", '"a\nb"', '"a" "b"', "1", "-1.5", "true", "false", "[:a, 'b', [true]]",
        "{draft: 0, 'live' => {on: true}, 1 => :one}"]
      expect(sources.map { |source| value(source) }).to eq(sources.map { |source| eval(source) }) # rubocop:disable Security/Eval
    end

    it "is nil for what is not a literal, also inside an Array or a Hash" do
      expect(["nil", "x", "User", "\"a\#{x}\"", ":\"a\#{x}\"", "x.y"].map { |source| value(source) }).to all(be_nil)
      expect(value("[:a, x]")).to eq([:a, nil])
      expect(value("{a: x, x => 1, b: {c: x}, **rest}")).to eq(a: nil, b: {c: nil})
    end

    it "is read for keyword arguments too" do
      call = call("foo(translate: true, enum: {draft: 0})")
      expect([call.argument(:translate).value, call.argument(:enum).value]).to eq([true, {draft: 0}])
    end
  end

  describe "#receiver" do
    it "is nil without a receiver" do
      expect(call("foo").receiver).to be_nil
    end

    it "gives the name of a static constant" do
      names = ["User.foo", "Admin::User.foo", "::User.foo", "::Admin::User.foo", "self::User.foo", "user.foo"]
        .map { |source| call(source).receiver.constant_name }
      expect(names).to eq(["User", "Admin::User", "::User", "::Admin::User", nil, nil])
    end

    it "tells whether it is self" do
      expect(["self.foo", "self.class.foo", "User.foo"].map { |source| call(source).receiver.self? })
        .to eq([true, false, false])
    end

    it "gives the call it is, with its own receiver" do
      receiver = call("User.model_name.human").receiver
      expect(receiver.call.name).to eq(:model_name)
      expect(receiver.call.receiver.constant_name).to eq("User")
      expect(call("User.human").receiver.call).to be_nil
    end
  end
end
