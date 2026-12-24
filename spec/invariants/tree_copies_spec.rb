# frozen_string_literal: true

require "spec_helper"

# Copying a tree costs about as much as building it, and large apps have hundreds of thousands of nodes: reading a file
# builds each node once.
RSpec.describe "Copies of the trees read from files" do
  let(:data) { I18n::Tasks::BaseTask.new.data }

  def nodes_built
    count = 0
    allow(I18n::Tasks::Data::Tree::Node).to receive(:new).and_wrap_original do |original, *args, **kwargs|
      count += 1
      original.call(*args, **kwargs)
    end
    yield
    count
  end

  describe "with a locale in several files" do
    in_test_app(
      "config/i18n-tasks.yml" => {
        "base_locale" => "en", "locales" => %w[en],
        "data" => {"read" => %w[config/locales/%{locale}.yml config/locales/*.%{locale}.yml]}
      }.to_yaml,
      "config/locales/en.yml" => {"en" => {"a" => {"b" => "B", "c" => "C"}, "d" => "D"}}.to_yaml,
      "config/locales/more.en.yml" => {"en" => {"a" => {"c" => "C2"}, "e" => {"f" => "F"}}}.to_yaml
    )

    it "builds each node of each file once" do
      data # reads nothing yet
      tree = nil
      # 5 nodes in `en.yml`, 5 in `more.en.yml` and the locale's root the files are merged into
      expect(nodes_built { tree = data["en"] }).to eq 11
      expect(tree.to_hash).to eq("en" => {"a" => {"b" => "B", "c" => "C2"}, "d" => "D", "e" => {"f" => "F"}})
    end

    it "links the nodes of every file to the merged tree, with the file each value comes from" do # as before
      paths = data["en"].leaves.to_h { |node| [node.full_key, node.data[:path]] }
      expect(paths).to eq(
        "en.a.b" => "config/locales/en.yml", "en.a.c" => "config/locales/more.en.yml",
        "en.d" => "config/locales/en.yml", "en.e.f" => "config/locales/more.en.yml"
      )
      expect(data["en"].leaves.map(&:root).uniq(&:object_id)).to eq [data["en"].first]
    end
  end
end
