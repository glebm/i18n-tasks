# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Warning about relative keys that Prism cannot resolve" do
  let(:config) { {"base_locale" => "en", "locales" => ["en"], "search" => {"paths" => %w[app/], "mode" => "rails"}} }

  def warning(command = "unused")
    TestCodebase.run_cmd_capture_stderr(command)
  end

  # With an unused key: with `strict: false`, `unused` scans again for the dynamic keys that could match it
  def write(files)
    TestCodebase.setup({"config/i18n-tasks.yml" => config.to_yaml, "config/locales/en.yml" => {"en" => {"old" => "Old"}}.to_yaml, **files})
  end

  in_test_app({})

  it "names the first places, once, though `unused` scans the source twice with `strict: false`" do
    config["search"]["strict"] = false
    write(
      "app/cells/card_cell.rb" => <<~RUBY,
        class CardCell
          def show
            t(".title")
          end
        end
      RUBY
      "app/cells/card/show.erb" => <<~ERB,
        <h1>é <%= t("full.key") %></h1>
        <p>
          <%= link_to t(".link"), "/" %>
          <% if x
               t(".second_line")
             end %>
        </p>
      ERB
      "app/helpers/a_helper.rb" => "module AHelper\n  def a = [t('.a'), t('.b'), t('.c')]\nend\n"
    )

    expect(warning.scan("Could not resolve").size).to eq(1)
    expect(warning).to include("Could not resolve 6 relative keys.")
      .and include("  app/cells/card_cell.rb:3 .title\n")
      .and include("  and 1 more\n")
    unresolved = I18n::Tasks::BaseTask.new.scanner.tap(&:keys).unresolved_relative_keys
    expect(unresolved.map(&:to_a)).to include(["app/cells/card/show.erb", 3, ".link"], ["app/cells/card/show.erb", 5, ".second_line"])
  end

  it "says `1 relative key`" do
    write("app/helpers/a_helper.rb" => "module AHelper\n  def a = t('.a')\nend\n")

    expect(warning("missing")).to include("Could not resolve 1 relative key.").and include("  app/helpers/a_helper.rb:2 .a\n")
  end

  it "warns with `mode: \"ruby\"`, which resolves no relative keys" do
    config["search"]["mode"] = "ruby"
    write("app/a.rb" => "t('.a')\nI18n.t('.b')\n")

    expect(warning).to include("Could not resolve 1 relative key.").and include("app/a.rb:1 .a")
  end

  it "warns about private methods and callbacks that no action of the class reaches" do
    write(
      "app/controllers/users_controller.rb" => <<~RUBY,
        class UsersController < ApplicationController
          before_action(only: :gone) { t(".callback") }
          before_action :load

          def show
            reached
          end

          private

          def load = t(".loaded")
          def reached = t(".reached")
          def helper = t(".unreached")
        end
      RUBY
      "app/mailers/user_mailer.rb" => <<~RUBY
        class UserMailer < ApplicationMailer
          def welcome
            mail(subject: subject_line)
          end

          private

          def subject_line = t(".line")
        end
      RUBY
    )

    expect(warning.scan(/^  \S+:\d+ \.\w+$/)).to contain_exactly(
      "  app/controllers/users_controller.rb:2 .callback",
      "  app/controllers/users_controller.rb:13 .unreached",
      "  app/mailers/user_mailer.rb:8 .line"
    )
  end

  it "does not warn about a key that a comment names, in the same or another file" do
    write(
      "app/helpers/a_helper.rb" => <<~RUBY,
        module AHelper
          # i18n-tasks-use t("users.show.first")
          def first = t(".first")
          def second = t(".second.text")
          def third = t(".third")
          # i18n-tasks-use t("users.show.not_third")
          def fourth = t(".fourth")
          # i18n-tasks-use t("last", scope: "users.show")
          def last = t(".last")
          # A relative key in a comment is not resolved either
          # i18n-tasks-use t(".fourth")
        end
      RUBY
      "app/views/users/show.html.erb" => %(<%# i18n-tasks-use t("users.show.second.text") %>\n<%= t("other.third") %>\n)
    )

    expect(warning.scan(/ (\.\S+)$/).flatten.uniq).to contain_exactly(".third", ".fourth")
  end

  it "does not warn about a key that a HAML or Slim comment names" do
    write(
      "app/helpers/a_helper.rb" => "module AHelper\n  def a = [t('.haml'), t('.slim'), t('.used')]\nend\n",
      "app/views/users/show.html.haml" => "-# i18n-tasks-use t('users.show.haml')\n= t('other.used')\n",
      "app/views/users/edit.html.slim" => "/ i18n-tasks-use t('users.edit.slim')\n"
    )

    expect(warning.scan(/ (\.\S+)$/).flatten).to eq([".used"])
  end

  it "resolves a relative key in a comment anywhere in an action" do
    write("app/controllers/users_controller.rb" => <<~RUBY)
      class UsersController < ApplicationController
        def show
          if x
            # i18n-tasks-use t(".a")
          end
          [
            # i18n-tasks-use t(".b")
            1
          ]
          load
        end

        private

        def load
          each do
            # i18n-tasks-use t(".c")
          end
        end
      end
    RUBY

    expect(warning).not_to include("Could not resolve")
    expect(I18n::Tasks::BaseTask.new.scanner.keys.map(&:key)).to contain_exactly("users.show.a", "users.show.b", "users.show.c")
  end

  it "resolves a relative key in a comment that is all a method has" do
    write("app/controllers/users_controller.rb" => <<~RUBY)
      class UsersController < ApplicationController
        # i18n-tasks-use t(".above")
        def show
          # i18n-tasks-use t(".a")
        end

        private

        def unreached
          # i18n-tasks-use t(".b")
        end
      end
    RUBY

    expect(warning.scan(/ (\.\S+)$/).flatten).to eq([".b"])
    expect(I18n::Tasks::BaseTask.new.scanner.keys.map(&:key)).to contain_exactly("users.above", "users.show.a")
  end

  it "warns about `.subject` in a comment on a `mail` call that no action reaches" do
    write("app/mailers/user_mailer.rb" => <<~RUBY)
      class UserMailer < ApplicationMailer
        private

        def send_it
          # i18n-tasks-use t(".subject")
          mail(to: "a@example.com")
        end
      end
    RUBY

    expect(warning).to include("Could not resolve 1 relative key.").and include(" .subject\n")
  end

  # Passes without the warning too: it guards against false alarms
  it "does not warn where the source has no relative key that could be resolved" do
    write(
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
    )

    expect(warning).not_to include("Could not resolve")
    config["search"]["strict"] = false
    write({})
    expect(warning).not_to include("Could not resolve")
  end

  it "does not warn if an extension resolves the key or says that it is not used" do
    stub_const("CellScopes", Class.new(I18n::Tasks::Scanners::Extensions::Extension) do
      def scopes(context)
        return [] if context.file_path.start_with?("app/unused/")

        [["card"]] if context.file_path.start_with?("app/cells/")
      end
    end)
    config["search"]["extensions"] = ["CellScopes"]
    write("app/cells/a.rb" => "t('.a')\n", "app/unused/b.rb" => "t('.b')\n", "app/other/c.rb" => "t('.c')\n")

    expect(warning.scan(/ (\.\S+)$/).flatten).to eq([".c"])
  end

  describe "health" do
    def health(source)
      write("config/locales/en.yml" => {"en" => {"x" => {"a" => "A"}}}.to_yaml, "app/helpers/a_helper.rb" => source)
      TestCodebase.run_cmd("normalize")
      result = nil
      stderr = TestCodebase.capture_stderr { TestCodebase.capture_stdout { result = TestCodebase.run_cli("health") } }
      [result, stderr]
    end

    it "fails and lists every key, without the warning" do
      result, stderr = health("t('x.a')\n#{(1..7).map { |i| "t('.k#{i}')\n" }.join}")

      expect(result).to eq(:exit1)
      expect(stderr.scan("Could not resolve 7 relative keys.").size).to eq(1)
      expect(stderr.scan(/^  \S+:\d+ (\S+)$/).flatten).to eq((1..7).map { |i| ".k#{i}" })
      expect(stderr).not_to include("[WARN]")
    end

    it "passes if a comment names the key" do
      result, stderr = health("# i18n-tasks-use t('x.a')\nt('.a')\n")

      expect(result).to be_nil
      expect(stderr).not_to include("Could not resolve")
    end
  end
end
