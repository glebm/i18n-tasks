# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Relative keys that Prism cannot resolve" do
  let(:search) { {"mode" => "rails"} }
  let(:task) { I18n::Tasks::BaseTask.new }

  in_test_app do
    {
      "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => %w[en], "search" => search}.to_yaml,
      **files
    }
  end

  def unresolved
    task.unresolved_relative_keys.map { |key| "#{key.path}:#{key.line_num} #{key.key}" }
  end

  def used_keys
    task.used_key_tree.key_names(root: true)
  end

  context "with Ruby and ERB files that have no scope" do
    let(:files) do
      {
        "app/cells/card_cell.rb" => <<~RUBY,
          class CardCell
            def show
              t(".title", default: :".name", count: 1)
            end
          end
        RUBY
        "app/cells/card/show.erb" => <<~ERB
          <h1>日本語版 <%= t("full.key") %></h1>
          <p>
            <%= link_to t(".link"), "/" %>
            <% if x
                 t(".second_line")
               end %>
          </p>
        ERB
      }
    end

    it "lists them with their file and line" do
      expect(unresolved).to contain_exactly(
        "app/cells/card_cell.rb:3 .title",
        "app/cells/card/show.erb:3 .link",
        "app/cells/card/show.erb:5 .second_line"
      )
    end
  end

  context "with mode: ruby" do
    let(:search) { {"mode" => "ruby"} }
    let(:files) { {"app/a.rb" => "t('.a')\nI18n.t('.b')\n"} }

    it "lists every relative key without a receiver" do
      expect(unresolved).to eq(["app/a.rb:1 .a"])
    end
  end

  context "with callbacks and private methods" do
    let(:files) do
      {
        "app/controllers/users_controller.rb" => <<~RUBY,
          class UsersController < ApplicationController
            before_action(only: :gone) { t(".callback") }
            before_action :load

            def show
              reached
            end

            private

            def load = t(".loaded")
            def reached = t(".message")
            def helper = t(".message")
          end
        RUBY
        "app/mailers/user_mailer.rb" => <<~RUBY
          class UserMailer < ApplicationMailer
            def welcome
              mail(subject: subject_line)
            end

            private

            def subject_line = t(".subject")

            def send_it
              # i18n-tasks-use t(".subject")
              mail(to: "a@example.com")
            end
          end
        RUBY
      }
    end

    it "lists the keys that no action of the class reaches" do
      expect(unresolved).to contain_exactly(
        "app/controllers/users_controller.rb:2 .callback",
        "app/controllers/users_controller.rb:13 .message",
        "app/mailers/user_mailer.rb:8 .subject",
        "app/mailers/user_mailer.rb:12 .subject"
      )
    end
  end

  context "with comments that name the full keys" do
    let(:files) do
      {
        "app/helpers/a_helper.rb" => <<~RUBY,
          module AHelper
            # i18n-tasks-use t("users.show.same_file")
            def same_file = t(".same_file")
            # i18n-tasks-use t("scoped", scope: "users.show")
            def scoped = t(".scoped")
            def other_files = [t(".in.erb"), t(".haml"), t(".slim")]
            def only_used = [t(".erb_call"), t(".haml_call")]
            # i18n-tasks-use t("users.show.not_suffix")
            def suffix = t(".suffix")
            # i18n-tasks-use t(".relative")
            def relative = t(".relative")
          end
        RUBY
        "app/views/users/show.html.erb" => %(<%# i18n-tasks-use t("users.show.in.erb") %>\n<%= t("other.erb_call") %>\n),
        "app/views/users/show.html.haml" => "-# i18n-tasks-use t('users.show.haml')\n= t('other.haml_call')\n",
        "app/views/users/edit.html.slim" => "/ i18n-tasks-use t('users.edit.slim')\n"
      }
    end

    it "lists only the keys that no comment names in full" do
      expect(task.unresolved_relative_keys.map(&:key)).to contain_exactly(".erb_call", ".haml_call", ".suffix", ".relative")
    end
  end

  context "with relative keys in comments" do
    let(:files) do
      {
        "app/controllers/users_controller.rb" => <<~RUBY
          class UsersController < ApplicationController
            # i18n-tasks-use t(".above")
            def index
              # i18n-tasks-use t(".only_a_comment")
            end

            def show
              if x
                # i18n-tasks-use t(".if")
              end
              [
                # i18n-tasks-use t(".array")
                1
              ]
              load
            end

            module Export
              def csv
                # i18n-tasks-use t(".module")
              end
            end

            private

            def load
              each do
                # i18n-tasks-use t(".block")
              end
            end

            def unreached
              # i18n-tasks-use t(".unreached")
            end
          end
        RUBY
      }
    end

    it "resolves them as calls in the same place" do
      expect(task.unresolved_relative_keys.map(&:key)).to eq([".unreached"])
      expect(used_keys).to contain_exactly(
        "users.above", "users.index.only_a_comment", "users.show.if", "users.show.array", "users.show.block", "users.csv.module"
      )
    end
  end

  context "without a relative key that could be resolved" do
    let(:files) do
      {
        "app/mailers/application_mailer.rb" => <<~RUBY,
          class ApplicationMailer < ActionMailer::Base
            private

            def set_from
              mail.from = "a@example.com"
            end

            def subject = default_i18n_subject
          end
        RUBY
        "app/helpers/a_helper.rb" => <<~'RUBY',
          module AHelper
            def a(x) = [t(".#{x}"), I18n.t(".b"), t("c", default: :".d", count: 1)]
          end
        RUBY
        "app/views/users/show.html.erb" => %(<%= t(".title") %>\n)
      }
    end

    it "lists none and does not warn" do
      expect(capture_stderr { task.used_tree(strict: false) }).not_to include("Could not resolve")
      expect(unresolved).to be_empty
    end
  end

  context "with an extension" do
    let(:search) { {"mode" => "rails", "extensions" => %w[CellScopes]} }
    let(:files) { {"app/cells/a.rb" => "t('.a')\n", "app/unused/b.rb" => "t('.b')\n", "app/other/c.rb" => "t('.c')\n"} }

    before do
      stub_const("CellScopes", Class.new(I18n::Tasks::Scanners::Extensions::Extension) do
        def scopes(context)
          return [] if context.file_path.start_with?("app/unused/")

          [["card"]] if context.file_path.start_with?("app/cells/")
        end
      end)
    end

    it "lists only the keys that the extension neither resolves nor says are not used" do
      expect(unresolved).to eq(["app/other/c.rb:1 .c"])
    end
  end
end
