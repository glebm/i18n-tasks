# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Unused keys" do
  let(:task) { I18n::Tasks::BaseTask.new }

  # https://github.com/glebm/i18n-tasks/issues/713
  # A leaf key usage (e.g. `t(:section)`) was shadowing/dropping nested keys under the
  # same root (e.g. `section.item.title`) when building the used-keys tree, causing those
  # nested keys to be falsely reported as unused.
  describe "issue #713: leaf key must not shadow nested keys with the same root" do
    in_test_app(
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

    it "does not report nested keys as unused when a leaf key shares the same root" do
      unused_key_names = task.unused_locale_forest.to_siblings.key_names(root: true)
      expect(unused_key_names).not_to include("en.section.item.title")
      expect(unused_key_names).not_to include("en.section.item.subtitle")
    end
  end

  describe "strict default" do
    in_test_app do
      {
        "config/i18n-tasks.yml" => {
          "base_locale" => "en",
          "locales" => ["en"],
          "search" => {"paths" => ["app/"], "strict" => strict_config}.compact
        }.to_yaml,
        "config/locales/en.yml" => {"en" => {"category" => {"books" => "Books"}}}.to_yaml,
        "app/models/example.rb" => %(I18n.t("category.\#{key}")\n)
      }
    end

    context "without search.strict" do
      let(:strict_config) { nil }

      it "does not infer dynamic keys" do
        expect(task.unused_locale_forest.to_siblings.key_names(root: true)).to contain_exactly("en.category.books")
        expect(task.unused_tree(locale: "en").key_names(root: true)).to contain_exactly("en.category.books")
      end
    end

    context "with search.strict set to false" do
      let(:strict_config) { false }

      it "infers dynamic keys" do
        expect(task.unused_locale_forest.to_siblings.key_names(root: true)).to be_empty
        expect(task.unused_tree(locale: "en").key_names(root: true)).to be_empty
      end

      it "does not infer dynamic keys with strict: true" do
        expect(task.unused_locale_forest(strict: true).to_siblings.key_names(root: true)).to contain_exactly("en.category.books")
      end
    end
  end

  # https://github.com/glebm/i18n-tasks/issues/738
  # Nested models (e.g. `Foo::Bar`) were wrongly dropping the modules, using only the class name
  # when building the tree, causing those model localizations
  # Rails resolves nested model names
  describe "Nested ActiveRecord model with Prism scanner (rails)" do
    let(:task) { I18n::Tasks::BaseTask.new }

    in_test_app(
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

    it "does not report nested model's localization as unused" do
      unused_key_names = task.unused_locale_forest.to_siblings.key_names(root: true)
      expect(unused_key_names).not_to include("en.activerecord.attributes.foo/bar.name")
    end
  end

  # https://github.com/glebm/i18n-tasks/issues/725
  describe "issue #725: namespaced model name and attribute keys" do
    let(:task) { I18n::Tasks::BaseTask.new }

    in_test_app do
      {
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
      }
    end

    context "with RailsModelMatcher" do
      let(:search_config) { {ast_matchers: %w[I18n::Tasks::Scanners::AstMatchers::RailsModelMatcher]} }

      it "does not report the namespaced model's localizations as unused" do
        expect(task.unused_locale_forest.to_siblings.key_names(root: true)).to be_empty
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
    in_test_app(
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

    it "does not report the plural forms of a dynamically used key as unused" do
      expect(task.unused_locale_forest.to_siblings.key_names(root: true)).to contain_exactly("en.category.nested.title")
    end
  end

  # https://github.com/glebm/i18n-tasks/issues/739
  describe "issue #739: STI parent model keys with Prism scanner (rails)" do
    in_test_app(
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

    it "marks parent translations used via STI fallback as used while keeping shadowed parent keys unused" do
      expect(task.unused_locale_forest.to_siblings.key_names(root: true)).to contain_exactly("en.activerecord.attributes.location.name")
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
        expect(task.unused_locale_forest.to_siblings.key_names(root: true)).to contain_exactly("en.activerecord.attributes.location.name")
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
        expect(task.unused_locale_forest.to_siblings.key_names(root: true)).to contain_exactly("en.activerecord.attributes.location.name")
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
        expect(task.unused_locale_forest.to_siblings.key_names(root: true)).to be_empty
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
        expect(task.unused_locale_forest.to_siblings.key_names(root: true)).to contain_exactly("en.activerecord.attributes.location.name")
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
        expect(task.unused_locale_forest.to_siblings.key_names(root: true)).to contain_exactly("en.labels.unused")
      end
    ensure
      TestCodebase.teardown
    end
  end

  describe "a locale root without keys" do
    in_test_app(
      "config/i18n-tasks.yml" => {"base_locale" => "en", "search" => {"paths" => ["app/"]}}.to_yaml,
      "config/locales/en.yml" => {"en" => {"used" => "Used"}}.to_yaml,
      # e.g. a translation file created for a locale that has no translations yet
      "config/locales/am-ET.yml" => "---\nam:\n",
      "app/views/example.html.erb" => "<%= t(\"used\") %>\n"
    )

    it "is not reported as an unused key" do
      expect(task.unused_locale_forest.to_siblings.key_names(root: true)).to be_empty
      expect(TestCodebase.run_cmd("unused", "-fkeys").strip).to eq("") # JRuby prints "\n" for `puts []`
    end
  end

  describe "plural keys under a blank key of a locale that is not configured" do
    in_test_app(
      "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en], "search" => {"paths" => ["app/"]}}.to_yaml,
      "config/locales/en.yml" => {"en" => {"title" => "Title"}, "en-GB" => {"" => {"one" => "a", "other" => "b"}}}.to_yaml,
      "app/views/example.html.erb" => "<%= t(\"title\") %>\n"
    )

    it "are reported as one plural key" do
      expect(task.unused_locale_forest.to_siblings.key_names(root: true)).to eq ["en-GB."]
    end
  end

  describe "plural keys of a locale that is not configured, used through a dynamic key" do
    in_test_app(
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

    it "are found in the locale's own keys" do
      expect(task.unused_locale_forest.to_siblings.key_names(root: true)).to be_empty
    end
  end

  describe "plural keys under a dotted key, used through a dynamic key" do
    in_test_app do
      plural = {"one" => "%{count} thing", "other" => "%{count} things"}
      {
        "config/i18n-tasks.yml" => {
          "base_locale" => "en", "locales" => %w[en], "search" => {"paths" => ["app/"], "strict" => false}
        }.to_yaml,
        "config/locales/en.yml" => {"en" => {"a.b" => plural, "shop" => {"c.d" => plural}}}.to_yaml,
        # `a.b` and `shop.c.d` match the dynamic keys, but `a.b.one` and `shop.c.d.one` do not
        "app/views/example.html.erb" => "<%= t(\"a.\#{x}\", count: 2) %> <%= t(\"shop.c.\#{y}\", count: 2) %>\n"
      }
    end

    it "are found as one plural key" do
      expect(task.unused_locale_forest.to_siblings.key_names(root: true)).to be_empty
    end
  end

  describe "dynamic keys with multibyte characters before the interpolation" do
    in_test_app(
      "config/i18n-tasks.yml" => {
        "base_locale" => "en",
        "locales" => ["en"],
        "search" => {"paths" => ["app/"], "strict" => false}
      }.to_yaml,
      "config/locales/en.yml" => {
        "en" => {
          "категория" => {
            "books" => {"title" => "Books"},
            "misc" => "Misc"
          }
        }
      }.to_yaml,
      "app/models/example.rb" => %(I18n.t("категория.\#{key}.title")\n)
    )

    it "keeps the part of the key after the interpolation" do
      expect(task.unused_locale_forest.to_siblings.key_names(root: true)).to contain_exactly("en.категория.misc")
    end
  end

  describe "keys used next to a key under them" do
    let(:unused) { task.unused_locale_forest.to_siblings.key_names(root: true) }

    in_test_app do
      plural = {"one" => "%{count} cat", "other" => "%{count} cats"}
      {
        "config/i18n-tasks.yml" => {
          "base_locale" => "en", "locales" => %w[en sv], "search" => {"paths" => ["app/"]}.merge(search)
        }.to_yaml,
        "config/locales/en.yml" => {"en" => {
          "section" => {"title" => "Title", "body" => "Body"},
          "referenced" => {"title" => "Title", "body" => "Body"},
          "ref" => :referenced,
          "cats" => plural,
          "sizes" => {"one" => "Small", "two" => "Large"},
          "mixed" => {"1" => "A cat", "other" => "Cats"},
          "preferences" => {"other" => "Other", "posting" => "Posting"},
          "dead" => plural
        }}.to_yaml,
        "config/locales/sv.yml" => {"sv" => {
          "sizes" => {"two" => "Stor"}, "preferences" => {"other" => "Annat"}, "dead" => {"other" => "x"}
        }}.to_yaml,
        "app/models/example.rb" => <<~RUBY
          class Example
            def keys(n)
              I18n.t("section")
              I18n.t("section.title")
              I18n.t("ref")
              I18n.t("referenced.title")
              I18n.t("cats", count: n)
              I18n.t("cats.one")
              I18n.t("sizes.one")
              I18n.t("mixed.other")
              I18n.t("preferences.other")
              I18n.t("preferences.posting")
            end
          end
        RUBY
      }
    end

    [{}, {"prism" => "rails"}, {"strict" => false}].each do |search_options|
      context "with search options #{search_options}" do
        let(:search) { search_options }

        it "keeps the other keys under a used key, and the plural groups with a used form" do
          expect(unused).to contain_exactly("en.dead", "sv.dead")
        end

        it "remove-unused keeps them in the files" do
          TestCodebase.run_cmd("remove-unused", "--confirm")

          en = YAML.load_file("config/locales/en.yml", permitted_classes: [Symbol])["en"]
          expect(en.keys).to contain_exactly(
            "section", "referenced", "ref", "cats", "sizes", "mixed", "preferences"
          )
          expect(en["cats"].keys).to eq %w[one other]
          expect(en["sizes"].keys).to eq %w[one two]
          expect(en["mixed"].keys).to eq %w[1 other]
          expect(YAML.load_file("config/locales/sv.yml")["sv"].keys).to contain_exactly("sizes", "preferences")
        end
      end
    end
  end

  describe "keys named like plural forms that are not a plural group" do
    in_test_app do
      {
        "config/i18n-tasks.yml" => {
          "base_locale" => "en", "locales" => %w[en ga], "search" => {"paths" => ["app/"]}
        }.to_yaml,
        "config/locales/en.yml" => {"en" => {
          "preferences" => {"other" => "Other", "posting" => "Posting"},
          "status" => {"other" => "Other", "open" => "Open"},
          "versions" => {"0" => "Draft", "1" => "First"}
        }}.to_yaml,
        "config/locales/ga.yml" => {"ga" => {
          "preferences" => {"other" => "Eile"},
          "status" => {"other" => "Eile", "open" => "Oscailte"},
          "own" => {"other" => "Eile", "open" => "Oscailte"}
        }}.to_yaml,
        "app/models/example.rb" => <<~RUBY
          I18n.t("preferences.other")
          I18n.t("preferences.posting")
          I18n.t("status.open")
          I18n.t("own.open")
          I18n.t("versions.1")
        RUBY
      }
    end

    # `ga.preferences.other` is used, although all keys under `ga.preferences` are plural forms:
    # https://github.com/glebm/i18n-tasks/issues/516
    it "are reported on their own" do
      expect(task.unused_locale_forest.to_siblings.key_names(root: true)).to contain_exactly(
        "en.status.other", "en.versions.0", "ga.status.other", "ga.own.other"
      )
    end

    it "remove-unused keeps the used keys next to them" do
      TestCodebase.run_cmd("remove-unused", "--confirm")

      expect(YAML.load_file("config/locales/en.yml")).to eq("en" => {
        "preferences" => {"other" => "Other", "posting" => "Posting"},
        "status" => {"open" => "Open"}, "versions" => {"1" => "First"}
      })
      expect(YAML.load_file("config/locales/ga.yml")).to eq("ga" => {
        "preferences" => {"other" => "Eile"}, "status" => {"open" => "Oscailte"}, "own" => {"open" => "Oscailte"}
      })
    end
  end

  describe "a plural group with a form that a dynamic key matches" do
    in_test_app(
      "config/i18n-tasks.yml" => {
        "base_locale" => "en", "locales" => %w[en], "search" => {"paths" => ["app/"], "strict" => false}
      }.to_yaml,
      "config/locales/en.yml" => {"en" => {"cats" => {"one" => "Cat", "other" => "Cats"}}}.to_yaml,
      "app/models/example.rb" => %(I18n.t("cats.o\#{x}er")\n)
    )

    it "is used as a whole" do
      expect(task.unused_locale_forest.to_siblings.key_names(root: true)).to be_empty
    end
  end

  describe "unused keys with plural names next to keys to keep" do
    in_test_app do
      locale = {"preferences" => {"other" => "Other", "title" => "Title"}, "cats" => {"one" => "Cat", "other" => "Cats"}}
      {
        "config/i18n-tasks.yml" => {
          "base_locale" => "en", "locales" => %w[en ga], "search" => {"paths" => ["app/"]},
          "ignore_unused" => ["cats.one"]
        }.to_yaml,
        "config/locales/en.yml" => {"en" => locale}.to_yaml,
        "config/locales/ga.yml" => {"ga" => locale}.to_yaml,
        "app/models/example.rb" => %(I18n.t("preferences.title")\n)
      }
    end

    it "are reported on their own, but not the other forms of a plural group with an ignored form" do
      expect(task.unused_locale_forest.to_siblings.key_names(root: true)).to contain_exactly(
        "en.preferences.other", "ga.preferences.other"
      )
    end

    it "remove-unused keeps the used and the ignored keys" do
      TestCodebase.run_cmd("remove-unused", "--confirm")

      %w[en ga].each do |locale|
        expect(YAML.load_file("config/locales/#{locale}.yml")).to eq(
          locale => {"cats" => {"one" => "Cat", "other" => "Cats"}, "preferences" => {"title" => "Title"}}
        )
      end
    end
  end

  describe "used keys next to used references" do
    let(:unused) { task.unused_locale_forest.to_siblings.key_names(root: true) }
    let(:source) { "" }

    in_test_app do
      {
        "config/i18n-tasks.yml" => {
          "base_locale" => "en", "locales" => %w[en], "search" => {"paths" => ["app/"]}
        }.to_yaml,
        "config/locales/en.yml" => {"en" => {
          "ref" => :target,
          "target" => {"title" => "Title", "body" => "Body"},
          "section" => {"nested" => {"ref" => :other, "body" => "Body"}, "body" => "Body"},
          "other" => "Other"
        }}.to_yaml,
        "app/models/example.rb" => source
      }
    end

    context "when a reference and a key under it are used" do
      let(:source) { %(I18n.t("ref")\nI18n.t("ref.title")\nI18n.t("section")\nI18n.t("other")\nI18n.t("section.body")\n) }

      it "keeps all the keys the reference points to" do
        expect(unused).to be_empty
        TestCodebase.run_cmd("remove-unused", "--confirm")
        expect(YAML.load_file("config/locales/en.yml", permitted_classes: [Symbol])["en"]["target"].keys)
          .to eq %w[title body]
      end

      it "does not count the use of the key under the reference as a use of the target" do
        target = task.used_key_tree.get("target")
        expect(target.data[:occurrences].map(&:line_num)).to eq [1]
        expect(target.children.to_a.map(&:key)).to eq ["title"]
      end
    end

    context "when only a key under the reference is used" do
      let(:source) { %(I18n.t("ref.title")\n) }

      it "reports the other keys the reference points to" do
        expect(unused).to include("en.target.body")
        expect(unused).not_to include("en.target.title", "en.ref")
      end
    end

    context "when a section and only a reference in it are used" do
      let(:source) { %(I18n.t("section")\nI18n.t("section.nested.ref")\nI18n.t("target")\nI18n.t("ref")\n) }

      it "keeps the other keys of the section" do
        expect(unused).to be_empty
        TestCodebase.run_cmd("remove-unused", "--confirm")
        expect(YAML.load_file("config/locales/en.yml", permitted_classes: [Symbol])["en"]["section"])
          .to eq("nested" => {"ref" => :other, "body" => "Body"}, "body" => "Body")
      end
    end

    ['"section.nested.ref"', '"section.nested.ref", "section"', '"section.nested.ref", "section", "section.body"']
      .each do |keys|
      context "when the source uses #{keys} in this order" do
        let(:source) { keys.split(", ").map { |key| "I18n.t(#{key})\n" }.join }

        it "keeps what the reference points to" do
          expect(unused).not_to include("en.other")
          expect(unused).not_to include(a_string_starting_with("en.section")) if keys.include?('"section"')
        end
      end
    end

    context "when a section, a section in it and only a reference in that are used" do
      let(:source) { %(I18n.t("section")\nI18n.t("section.nested")\nI18n.t("section.nested.ref")\n) }

      it "keeps the other keys of both" do
        expect(unused).not_to include(a_string_starting_with("en.section"), "en.other")
      end
    end
  end

  describe "a dynamic key and a dynamic key under it" do
    keys = ["category.\#{key}", "category.\#{key}.title"]
    [keys, keys.reverse].product([{}, {"prism" => "ruby"}]).each do |ordered_keys, search_options|
      context "when the source uses #{ordered_keys.join(" before ")} with #{search_options}" do
        let(:task) { I18n::Tasks::BaseTask.new }

        around do |ex|
          TestCodebase.setup(
            "config/i18n-tasks.yml" => {
              "base_locale" => "en", "locales" => %w[en], "search" => {"strict" => false}.merge(search_options)
            }.to_yaml,
            "config/locales/en.yml" => {
              "en" => {"category" => {"books" => "Books", "films" => {"title" => "Films", "body" => "Body"}}}
            }.to_yaml,
            "app/models/example.rb" => ordered_keys.map { |key| "I18n.t(\"#{key}\")\n" }.join
          )
          TestCodebase.in_test_app_dir { ex.run }
          TestCodebase.teardown
        end

        it "counts both as used" do
          expect(task.unused_locale_forest.to_siblings.key_names(root: true)).to eq ["en.category.films.body"]
        end
      end
    end
  end
end
