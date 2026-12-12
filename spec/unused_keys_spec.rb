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
      expect(task).to receive(:used_tree).once.and_call_original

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

  describe "issue #470: relative keys in a block passed to render layout with Prism scanner" do
    around do |ex|
      TestCodebase.setup(
        "config/i18n-tasks.yml" => {
          base_locale: "en",
          locales: %w[en],
          search: {paths: %w[app/], prism: "rails"}
        }.to_yaml,
        "app/views/shared/_landing_layout.html.erb" => <<~ERB,
          <h1><%= t(".title") %></h1>
          <%= yield %>
        ERB
        "app/views/devise/sessions/new.html.erb" => <<~ERB,
          <p><%= t(".intro") %></p>
          <%= render layout: "shared/landing_layout" do %>
            <% if devise_mapping.registerable? %>
              <%= t(".sign_up") %>
            <% end %>
            <%= form_with(url: session_path) do |f| %>
              <%= f.submit t(".sign_in") %>
            <% end %>
            <%= render(layout: "box", locals: {x: 1}) do |box| %>
              <%= t(".boxed") %>
            <% end %>
            <%# i18n-tasks-use t(".commented") %>
          <% end %>
          <p><%= t(".outro") %></p>
        ERB
        "config/locales/en.yml" => {"en" => {}}.to_yaml
      )
      TestCodebase.in_test_app_dir { ex.call }
      TestCodebase.teardown
    end

    it "resolves them against the layout" do
      used = task.used_tree.leaves.to_h { |leaf| [leaf.full_key(root: false), leaf.data[:occurrences].first.path] }
      expect(used).to eq(
        "shared.landing_layout.title" => "app/views/shared/_landing_layout.html.erb",
        "devise.sessions.new.intro" => "app/views/devise/sessions/new.html.erb",
        "shared.landing_layout.sign_up" => "app/views/devise/sessions/new.html.erb",
        "shared.landing_layout.sign_in" => "app/views/devise/sessions/new.html.erb",
        "devise.sessions.box.boxed" => "app/views/devise/sessions/new.html.erb",
        "shared.landing_layout.commented" => "app/views/devise/sessions/new.html.erb",
        "devise.sessions.new.outro" => "app/views/devise/sessions/new.html.erb"
      )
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
end
