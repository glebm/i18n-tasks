# frozen_string_literal: true

require "spec_helper"

# Rails engines add their own app/views and app/components to the view paths, so the relative keys of their
# templates come from the path under those folders, as in the host app.
RSpec.describe "Prism relative keys in views of an engine" do
  in_test_app(
    "config/i18n-tasks.yml" => {
      "base_locale" => "en",
      "locales" => ["en"],
      "search" => {"paths" => %w[app/ engines/ webapp/], "prism" => "rails"}
    }.to_yaml,
    "app/views/users/show.html.erb" => %(<%= t(".title") %>\n),
    "engines/blog/app/views/blog/posts/show.html.erb" => %(<%= t(".title") %>\n),
    "engines/blog/app/views/blog/posts/_form.html.erb" => %(<%= t(".submit") %>\n),
    "engines/blog/app/components/blog/card_component.html.erb" => %(<%= t(".heading") %>\n),
    "engines/my_app/app/views/admin/index.html.erb" => %(<%= t(".heading") %>\n),
    # A ViewComponent sidecar template uses the scope of its component.
    "app/components/blog/card_component/card_component.html.erb" => %(<%= t(".footer") %>\n),
    # Not a Rails view folder: `webapp/views/` is not `app/views/`.
    "webapp/views/users/show.html.erb" => %(<%= t(".not_a_view") %>\n)
  )

  it "uses the path under the engine's app/views or app/components" do
    expect(I18n::Tasks::BaseTask.new.used_tree.key_names.map(&:to_s)).to match_array(
      %w[users.show.title blog.posts.show.title blog.posts.form.submit blog.card_component.heading admin.index.heading
        blog.card_component.footer]
    )
  end
end
