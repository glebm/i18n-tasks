# frozen_string_literal: true

require "spec_helper"

# Extensions as a project would write them, for the cases in skills/i18n-tasks-prism-matcher/references/prism-extensions.md: cells, ViewComponent in another
# folder, and ActiveModel attributes of AttrJson models (#738).
module PrismExtensionExamples
  # Cells (cells-rails): Decidim::HeroCell and its templates in app/cells/decidim/hero/ resolve ".title" to
  # "decidim.hero.title", as Cell::Translation does.
  class CellKeyScope < I18n::Tasks::Scanners::PrismMatchers::Extension
    ROOT = %r{\A(?:.*/)?app/cells/}

    def scopes(context)
      return unless context.file_path&.match?(ROOT)

      if context.template?
        [template_path(context.file_path, ROOT)[0...-1]]
      elsif context.class_name&.end_with?("Cell")
        [class_path(context, suffix: "_cell")]
      else
        []
      end
    end
  end

  # ViewComponent in app/frontend/components instead of app/components.
  class FrontendComponentKeyScope < I18n::Tasks::Scanners::PrismMatchers::RailsKeyScopes::ViewComponent
    def root
      %r{\A(?:.*/)?app/frontend/components/}
    end
  end

  # `human_attribute_name` of AttrJson models uses `activemodel`, not `activerecord`.
  class AttrJsonMatcher < I18n::Tasks::Scanners::PrismMatchers::Extension
    def messages
      %i[human_attribute_name]
    end

    def match(node, context)
      model = context.model_key(node.receiver)
      return unless model && context.model_includes(model).include?("AttrJson::Model")

      args, = arguments(node)
      attribute = literal_string(args.first)
      return unless attribute

      keys = [model, *context.model_ancestors(model)].map { |key| "activemodel.attributes.#{key}.#{attribute}" }
      translation(keys.first, candidate_keys: [*keys.drop(1), "attributes.#{attribute}"])
    end
  end
end

RSpec.describe "Prism extensions for cells, ViewComponent and AttrJson" do
  def used_keys
    I18n::Tasks::BaseTask.new.used_tree.key_names.map(&:to_s)
  end

  describe "a key scope for cells" do
    in_test_app(
      "config/i18n-tasks.yml" => {
        "base_locale" => "en",
        "locales" => ["en"],
        "search" => {"prism" => "rails", "paths" => %w[app/ decidim-core/],
                     "extensions" => %w[PrismExtensionExamples::CellKeyScope]}
      }.to_yaml,
      "decidim-core/app/cells/decidim/hero_cell.rb" => <<~RUBY,
        module Decidim
          class HeroCell < Decidim::ViewModel
            def show
              render
            end

            private

            def link_text
              t(".more")
            end
          end
        end
      RUBY
      "decidim-core/app/cells/decidim/hero/show.erb" => %(<%= t(".title") %>\n),
      "decidim-core/app/cells/decidim/conferences/speaker_cell.rb" => <<~RUBY,
        module Decidim::Conferences
          class SpeakerCell < Decidim::ViewModel
            def site = t(".site")
          end
        end
      RUBY
      "app/cells/decidim/hero/_details.erb" => %(<%= t(".details") %>\n),
      "app/cells/support.rb" => %(t(".outside_a_cell")\n)
    )

    it "resolves relative keys in cells and their templates" do
      expect(used_keys).to match_array(
        %w[decidim.hero.more decidim.hero.title decidim.hero.details decidim.conferences.speaker.site]
      )
    end
  end

  describe "ViewComponent in another folder" do
    in_test_app(
      "config/i18n-tasks.yml" => {
        "base_locale" => "en",
        "locales" => ["en"],
        "search" => {"prism" => "rails", "extensions" => %w[PrismExtensionExamples::FrontendComponentKeyScope]}
      }.to_yaml,
      "app/frontend/components/blog/card_component.rb" => <<~RUBY,
        module Blog
          class CardComponent < ViewComponent::Base
            def title = t(".title")
          end
        end
      RUBY
      "app/frontend/components/blog/card_component/card_component.html.erb" => %(<%= t(".footer") %>\n),
      "app/components/blog/list_component.html.erb" => %(<%= t(".empty") %>\n)
    )

    it "resolves relative keys there and in app/components" do
      expect(used_keys).to match_array(%w[blog.card_component.title blog.card_component.footer blog.list_component.empty])
    end
  end

  describe "a matcher for AttrJson models" do
    in_test_app(
      "config/i18n-tasks.yml" => {
        "base_locale" => "en",
        "locales" => ["en"],
        "search" => {"prism" => "rails", "extensions" => %w[PrismExtensionExamples::AttrJsonMatcher]}
      }.to_yaml,
      "app/models/attr_json_models/foo/bar.rb" => <<~RUBY,
        module AttrJsonModels
          module Foo
            class Bar
              include AttrJson::Model

              def label = self.class.human_attribute_name(:label)
            end
          end
        end
      RUBY
      "app/models/user.rb" => "class User < ApplicationRecord\nend\n",
      "app/views/users/show.html.erb" => <<~ERB
        <%= AttrJsonModels::Foo::Bar.human_attribute_name(:attribute) %>
        <%= User.human_attribute_name(:name) %>
      ERB
    )

    it "replaces the Rails rule for those models only" do
      expect(used_keys).to match_array(
        %w[activemodel.attributes.attr_json_models/foo/bar.label activemodel.attributes.attr_json_models/foo/bar.attribute
          activerecord.attributes.user.name]
      )
    end
  end
end
