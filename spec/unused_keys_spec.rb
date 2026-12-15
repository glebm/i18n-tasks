# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Unused keys" do
  let(:task) { I18n::Tasks::BaseTask.new }

  # https://github.com/glebm/i18n-tasks/issues/713
  # A leaf key usage (e.g. `t(:section)`) was shadowing/dropping nested keys under the
  # same root (e.g. `section.item.title`) when building the used-keys tree, causing those
  # nested keys to be falsely reported as unused.
  describe "issue #713: leaf key must not shadow nested keys with the same root" do
    around do |ex|
      TestCodebase.setup(
        "config/i18n-tasks.yml" => {
          "base_locale" => "en",
          "locales" => ["en"],
          "search" => {"paths" => ["app/"]}
        }.to_yaml,
        "config/locales/en.yml" => {
          "en" => {
            "section" => {
              "item" => {
                "title" => "Title",
                "subtitle" => "Subtitle"
              }
            }
          }
        }.to_yaml,
        "app/views/example.html.erb" => <<~ERB
          <%= t("section.item.title") %>
          <%= t("section.item.subtitle") %>
          <%= t(:section) %>
        ERB
      )
      TestCodebase.in_test_app_dir { ex.call }
      TestCodebase.teardown
    end

    it "does not report nested keys as unused when a leaf key shares the same root" do
      unused_key_names = task.unused_keys.key_names(root: true)
      expect(unused_key_names).not_to include("en.section.item.title")
      expect(unused_key_names).not_to include("en.section.item.subtitle")
    end
  end

  describe "#unused_keys" do
    around do |ex|
      TestCodebase.setup(
        "config/i18n-tasks.yml" => {
          "base_locale" => "en",
          "locales" => %w[en es],
          "search" => {"paths" => ["app/"]}
        }.to_yaml,
        "config/locales/en.yml" => {"en" => {"used" => "Used", "unused" => "Unused"}}.to_yaml,
        "config/locales/es.yml" => {"es" => {"used" => "Usado", "unused" => "No usado"}}.to_yaml,
        "app/views/example.html.erb" => %(<%= t("used") %>\n),
        "app/models/example.rb" => %(I18n.t("used")\n)
      )
      TestCodebase.in_test_app_dir { ex.call }
      TestCodebase.teardown
    end

    it "finds the used keys once for all the locales" do
      expect(task).to receive(:build_used_key_tree).once.and_call_original

      unused_key_names = task.unused_keys.key_names(root: true)

      expect(unused_key_names).to contain_exactly("en.unused", "es.unused")
    end

    it "parses the source once for the strict and the non-strict scans" do
      expect_any_instance_of(I18n::Tasks::Scanners::RubyScanner) # rubocop:disable RSpec/AnyInstance
        .to receive(:path_to_ast_and_comments).once.and_call_original

      task.unused_keys(strict: false)
    end
  end

  describe "strict default" do
    around do |ex|
      TestCodebase.setup(
        "config/i18n-tasks.yml" => {
          "base_locale" => "en",
          "locales" => ["en"],
          "search" => {"paths" => ["app/"], "strict" => strict_config}.compact
        }.to_yaml,
        "config/locales/en.yml" => {"en" => {"category" => {"books" => "Books"}}}.to_yaml,
        "app/models/example.rb" => %(I18n.t("category.\#{key}")\n)
      )
      TestCodebase.in_test_app_dir { ex.call }
      TestCodebase.teardown
    end

    context "without search.strict" do
      let(:strict_config) { nil }

      it "does not infer dynamic keys" do
        expect(task.unused_keys.key_names(root: true)).to contain_exactly("en.category.books")
        expect(task.unused_tree(locale: "en").key_names(root: true)).to contain_exactly("en.category.books")
      end
    end

    context "with search.strict set to false" do
      let(:strict_config) { false }

      it "infers dynamic keys" do
        expect(task.unused_keys.key_names(root: true)).to be_empty
        expect(task.unused_tree(locale: "en").key_names(root: true)).to be_empty
      end

      it "does not infer dynamic keys with strict: true" do
        expect(task.unused_keys(strict: true).key_names(root: true)).to contain_exactly("en.category.books")
      end
    end
  end

  # https://github.com/glebm/i18n-tasks/issues/738
  # Nested models (e.g. `Foo::Bar`) were wrongly dropping the modules, using only the class name
  # when building the tree, causing those model localizations
  # Rails resolves nested model names
  describe "Nested ActiveRecord model with Prism scanner (rails)" do
    let(:task) { I18n::Tasks::BaseTask.new }

    around do |ex|
      TestCodebase.setup(
        "config/i18n-tasks.yml" => {
          base_locale: "en",
          locales: %w[en],
          search: {paths: %w[app/], prism: "rails"}
        }.to_yaml,
        "app/models/foo/bar.rb" => <<~RUBY,
          module Foo
            class Bar < ApplicationRecord
              attr_accessor :name

              def localized_name = Foo::Bar.human_attribute_name(:name)
            end
          end
        RUBY
        "config/locales/en.yml" => {
          "en" => {
            "activerecord" => {
              "attributes" => {"foo/bar" => {"name" => "Name"}}
            }
          }
        }.to_yaml
      )
      TestCodebase.in_test_app_dir { ex.call }
      TestCodebase.teardown
    end

    it "does not report nested model's localization as unused" do
      unused_key_names = task.unused_keys.key_names(root: true)
      expect(unused_key_names).not_to include("en.activerecord.attributes.foo/bar.name")
    end
  end

  # https://github.com/glebm/i18n-tasks/issues/725
  describe "issue #725: namespaced model name and attribute keys" do
    let(:task) { I18n::Tasks::BaseTask.new }

    around do |ex|
      TestCodebase.setup(
        "config/i18n-tasks.yml" => {
          base_locale: "en",
          locales: %w[en],
          search: {paths: %w[app/]}.merge(search_config)
        }.to_yaml,
        "app/models/report.rb" => <<~RUBY,
          class Report
            def labels
              [Foo::Bar.model_name.human, Foo::Bar.human_attribute_name(:name)]
            end
          end
        RUBY
        "config/locales/en.yml" => {
          "en" => {
            "activerecord" => {
              "models" => {"foo/bar" => {"one" => "Bar", "other" => "Bars"}},
              "attributes" => {"foo/bar" => {"name" => "Name"}}
            }
          }
        }.to_yaml
      )
      TestCodebase.in_test_app_dir { ex.call }
      TestCodebase.teardown
    end

    context "with RailsModelMatcher" do
      let(:search_config) { {ast_matchers: %w[I18n::Tasks::Scanners::AstMatchers::RailsModelMatcher]} }

      it "does not report the namespaced model's localizations as unused" do
        expect(task.unused_keys.key_names(root: true)).to be_empty
      end
    end

    context "with the Prism scanner" do
      let(:search_config) { {prism: "rails"} }

      it "finds the namespaced model's keys" do
        expect(task.used_tree.key_names).to include(
          "activerecord.models.foo/bar.one",
          "activerecord.attributes.foo/bar.name"
        )
      end
    end
  end

  # https://github.com/glebm/i18n-tasks/issues/270
  describe "issue #270: dynamic keys with plural forms" do
    around do |ex|
      TestCodebase.setup(
        "config/i18n-tasks.yml" => {
          "base_locale" => "en",
          "locales" => ["en"],
          "search" => {"paths" => ["app/"], "strict" => false}
        }.to_yaml,
        "config/locales/en.yml" => {
          "en" => {
            "category" => {
              "books" => {"one" => "Book", "other" => "Books"},
              "nested" => {"title" => "Title"}
            }
          }
        }.to_yaml,
        "app/models/example.rb" => %(I18n.t("category.\#{key}", count: count)\n)
      )
      TestCodebase.in_test_app_dir { ex.call }
      TestCodebase.teardown
    end

    it "does not report the plural forms of a dynamically used key as unused" do
      expect(task.unused_keys.key_names(root: true)).to contain_exactly("en.category.nested.title")
    end
  end

  # https://github.com/glebm/i18n-tasks/issues/739
  describe "issue #739: STI parent model keys with Prism scanner (rails)" do
    around do |ex|
      TestCodebase.setup(
        "config/i18n-tasks.yml" => {
          base_locale: "en",
          locales: %w[en],
          search: {paths: %w[app/], prism: "rails"}
        }.to_yaml,
        "app/models/location.rb" => <<~RUBY,
          class Location < ApplicationRecord
          end
        RUBY
        "app/models/datacenter.rb" => <<~RUBY,
          class Datacenter < Location
          end
        RUBY
        "app/views/datacenters/show.html.erb" => <<~ERB,
          <%= Datacenter.human_attribute_name(:identifier) %>
          <%= Datacenter.human_attribute_name(:name) %>
          <%= Datacenter.model_name.human %>
        ERB
        "config/locales/en.yml" => {
          "en" => {
            "activerecord" => {
              "models" => {
                "location" => {"one" => "Location", "other" => "Locations"}
              },
              "attributes" => {
                "location" => {"identifier" => "Identifier", "name" => "Parent Name"},
                "datacenter" => {"name" => "Datacenter Name"}
              }
            }
          }
        }.to_yaml
      )
      TestCodebase.in_test_app_dir { ex.call }
      TestCodebase.teardown
    end

    it "marks parent translations used via STI fallback as used while keeping shadowed parent keys unused" do
      expect(task.unused_keys.key_names(root: true)).to contain_exactly("en.activerecord.attributes.location.name")
    end
  end

  describe "candidate key resolution edge cases" do
    it "only selects keys for each locale when data.read paths lack %{locale}" do
      TestCodebase.setup(
        "config/i18n-tasks.yml" => {
          base_locale: "en",
          locales: %w[en es],
          data: {read: ["config/locales/*.yml"]},
          search: {paths: %w[app/], prism: "rails"}
        }.to_yaml,
        "app/models/location.rb" => "class Location < ApplicationRecord\nend\n",
        "app/models/datacenter.rb" => "class Datacenter < Location\nend\n",
        "app/views/datacenters/show.html.erb" => "<%= Datacenter.human_attribute_name(:name) %>\n",
        "config/locales/shared.yml" => {
          "en" => {
            "activerecord" => {
              "attributes" => {
                "location" => {"name" => "Parent Name"},
                "datacenter" => {"name" => "Datacenter Name"}
              }
            }
          },
          "es" => {
            "activerecord" => {
              "attributes" => {
                "location" => {"name" => "Nombre"}
              }
            }
          }
        }.to_yaml
      )

      TestCodebase.in_test_app_dir do
        expect(task.unused_keys.key_names(root: true)).to contain_exactly("en.activerecord.attributes.location.name")
      end
    ensure
      TestCodebase.teardown
    end

    it "resolves candidate keys per root for extra locales embedded in another locale's file" do
      TestCodebase.setup(
        "config/i18n-tasks.yml" => {
          base_locale: "en",
          locales: %w[en],
          search: {paths: %w[app/], prism: "rails"}
        }.to_yaml,
        "app/models/location.rb" => "class Location < ApplicationRecord\nend\n",
        "app/models/datacenter.rb" => "class Datacenter < Location\nend\n",
        "app/views/datacenters/show.html.erb" => "<%= Datacenter.human_attribute_name(:name) %>\n",
        "config/locales/en.yml" => {
          "en" => {
            "activerecord" => {
              "attributes" => {
                "location" => {"name" => "Parent Name"},
                "datacenter" => {"name" => "Datacenter Name"}
              }
            }
          },
          "en-GB" => {
            "activerecord" => {
              "attributes" => {
                "location" => {"name" => "Parent Name GB"}
              }
            }
          }
        }.to_yaml
      )

      TestCodebase.in_test_app_dir do
        expect(task.unused_keys.key_names(root: true)).to contain_exactly("en.activerecord.attributes.location.name")
      end
    ensure
      TestCodebase.teardown
    end

    it "resolves candidate keys attached to branch nodes in the used tree" do
      TestCodebase.setup(
        "config/i18n-tasks.yml" => {
          base_locale: "en",
          locales: %w[en],
          search: {paths: %w[app/], prism: "rails"}
        }.to_yaml,
        "app/controllers/events_controller.rb" => <<~RUBY,
          class EventsController < ApplicationController
            def create
              t(".help")
              t(".help.link")
            end
          end
        RUBY
        "config/locales/en.yml" => {
          "en" => {
            "events" => {
              "help" => {
                "title" => "Help Title",
                "link" => "Help Link"
              }
            }
          }
        }.to_yaml
      )

      TestCodebase.in_test_app_dir do
        expect(task.unused_keys.key_names(root: true)).to be_empty
      end
    ensure
      TestCodebase.teardown
    end

    it "treats external keys as shadowing parent fallback candidates" do
      TestCodebase.setup(
        "config/i18n-tasks.yml" => {
          base_locale: "en",
          locales: %w[en],
          data: {external: ["config/locales/external/%{locale}.yml"]},
          search: {paths: %w[app/], prism: "rails"}
        }.to_yaml,
        "app/models/location.rb" => "class Location < ApplicationRecord\nend\n",
        "app/models/datacenter.rb" => "class Datacenter < Location\nend\n",
        "app/views/datacenters/show.html.erb" => "<%= Datacenter.human_attribute_name(:name) %>\n",
        "config/locales/external/en.yml" => {
          "en" => {
            "activerecord" => {
              "attributes" => {
                "datacenter" => {"name" => "External Datacenter Name"}
              }
            }
          }
        }.to_yaml,
        "config/locales/en.yml" => {
          "en" => {
            "activerecord" => {
              "attributes" => {
                "location" => {"name" => "Parent Name"}
              }
            }
          }
        }.to_yaml
      )

      TestCodebase.in_test_app_dir do
        expect(task.unused_keys.key_names(root: true)).to contain_exactly("en.activerecord.attributes.location.name")
      end
    ensure
      TestCodebase.teardown
    end

    it "marks Symbol reference targets of resolved fallback keys as used and guards against cycles" do
      TestCodebase.setup(
        "config/i18n-tasks.yml" => {
          base_locale: "en",
          locales: %w[en],
          search: {paths: %w[app/], prism: "rails"}
        }.to_yaml,
        "app/models/location.rb" => "class Location < ApplicationRecord\nend\n",
        "app/models/datacenter.rb" => "class Datacenter < Location\nend\n",
        "app/views/datacenters/show.html.erb" => <<~ERB,
          <%= Datacenter.human_attribute_name(:identifier) %>
          <%= Datacenter.human_attribute_name(:looped) %>
        ERB
        "config/locales/en.yml" => {
          "en" => {
            "activerecord" => {
              "attributes" => {
                "location" => {
                  "identifier" => :"labels.identifier",
                  "looped" => :"labels.looped_target"
                }
              }
            },
            "labels" => {
              "identifier" => :"common.identifier",
              "looped_target" => :"activerecord.attributes.location.looped",
              "unused" => "Unused"
            },
            "common" => {
              "identifier" => "Identifier"
            }
          }
        }.to_yaml
      )

      TestCodebase.in_test_app_dir do
        expect(task.unused_keys.key_names(root: true)).to contain_exactly("en.labels.unused")
      end
    ensure
      TestCodebase.teardown
    end
  end

  describe "a locale root without keys" do
    around do |ex|
      TestCodebase.setup(
        "config/i18n-tasks.yml" => {"base_locale" => "en", "search" => {"paths" => ["app/"]}}.to_yaml,
        "config/locales/en.yml" => {"en" => {"used" => "Used"}}.to_yaml,
        # e.g. a translation file created for a locale that has no translations yet
        "config/locales/am-ET.yml" => "---\nam:\n",
        "app/views/example.html.erb" => "<%= t(\"used\") %>\n"
      )
      TestCodebase.in_test_app_dir { ex.call }
      TestCodebase.teardown
    end

    it "is not reported as an unused key" do
      expect(task.unused_keys.key_names(root: true)).to be_empty
      expect(TestCodebase.run_cmd("unused", "-fkeys").strip).to eq("") # JRuby prints "\n" for `puts []`
    end
  end

  describe "plural keys of a locale that is not configured" do
    around do |ex|
      TestCodebase.setup(
        "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en], "search" => {"paths" => ["app/"]}}.to_yaml,
        # `en-GB` keys in `en.yml`, with no `en-GB.yml` and no such plural forms in `en`
        "config/locales/en.yml" => {
          "en" => {"title" => "Title"},
          "en-GB" => {"colours" => {"one" => "%{count} colour", "other" => "%{count} colours"}}
        }.to_yaml,
        "app/views/example.html.erb" => "<%= t(\"title\") %> <%= t(\"colours\", count: 2) %>\n"
      )
      TestCodebase.in_test_app_dir { ex.call }
      TestCodebase.teardown
    end

    it "does not read the locale's files again for a candidate key" do
      root = task.data["en"].get("en-GB")
      expect(task.data).not_to receive(:[]).with("en-GB")
      allow(task.data).to receive(:[]).and_call_original
      used = I18n::Tasks::UnusedKeys::UsedPaths.new
      task.send(:add_resolved_key_and_references!, used, "colours.one", "en-GB", root)
      expect(used.to_a.map(&:to_s)).to contain_exactly("colours.one", "colours")
    end

    it "does not read the locale's files again" do
      expect(task.data).not_to receive(:[]).with("en-GB")
      allow(task.data).to receive(:[]).and_call_original
      task.unused_keys
    end
  end

  describe "plural keys under a blank key of a locale that is not configured" do
    around do |ex|
      TestCodebase.setup(
        "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en], "search" => {"paths" => ["app/"]}}.to_yaml,
        "config/locales/en.yml" => {"en" => {"title" => "Title"}, "en-GB" => {"" => {"one" => "a", "other" => "b"}}}.to_yaml,
        "app/views/example.html.erb" => "<%= t(\"title\") %>\n"
      )
      TestCodebase.in_test_app_dir { ex.call }
      TestCodebase.teardown
    end

    it "are reported as one plural key" do
      expect(task.unused_keys.key_names(root: true)).to eq ["en-GB."]
    end
  end

  describe "plural keys of a locale that is not configured, used through a dynamic key" do
    around do |ex|
      TestCodebase.setup(
        "config/i18n-tasks.yml" => {
          "base_locale" => "en", "locales" => %w[en], "search" => {"paths" => ["app/"], "strict" => false}
        }.to_yaml,
        # `en-GB` keys in `en.yml`, with no `en-GB.yml` and no such plural forms in `en`
        "config/locales/en.yml" => {
          "en" => {"title" => "Title"},
          "en-GB" => {"shop" => {"colours" => {"one" => "%{count} colour", "other" => "%{count} colours"}}}
        }.to_yaml,
        # `shop.colours` matches the dynamic key `shop.#{name}`, but `shop.colours.one` does not
        "app/views/example.html.erb" => "<%= t(\"title\") %> <%= t(\"shop.\#{name}\", count: 2) %>\n"
      )
      TestCodebase.in_test_app_dir { ex.call }
      TestCodebase.teardown
    end

    it "are found in the locale's own keys" do
      expect(task.unused_keys.key_names(root: true)).to be_empty
    end
  end

  describe "plural keys under a dotted key, used through a dynamic key" do
    around do |ex|
      plural = {"one" => "%{count} thing", "other" => "%{count} things"}
      TestCodebase.setup(
        "config/i18n-tasks.yml" => {
          "base_locale" => "en", "locales" => %w[en], "search" => {"paths" => ["app/"], "strict" => false}
        }.to_yaml,
        "config/locales/en.yml" => {"en" => {"a.b" => plural, "shop" => {"c.d" => plural}}}.to_yaml,
        # `a.b` and `shop.c.d` match the dynamic keys, but `a.b.one` and `shop.c.d.one` do not
        "app/views/example.html.erb" => "<%= t(\"a.\#{x}\", count: 2) %> <%= t(\"shop.c.\#{y}\", count: 2) %>\n"
      )
      TestCodebase.in_test_app_dir { ex.call }
      TestCodebase.teardown
    end

    it "are found as one plural key" do
      expect(task.unused_keys.key_names(root: true)).to be_empty
    end
  end
end
