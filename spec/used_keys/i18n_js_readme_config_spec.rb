# frozen_string_literal: true

require "spec_helper"

# Pins current behaviour: the README's `search.scanners` example for i18n-js finds lowercase `i18n.t` in JavaScript,
# and leaves the other files to the default scanners.
RSpec.describe "The README's search config for i18n-js" do
  readme = File.read(File.expand_path("../../README.md", __dir__), encoding: "UTF-8")
  section = readme[/^#### JavaScript and other files read by the regexp scanner\n.*?```yaml\n(.*?)```/m, 1]
  readme_config = YAML.safe_load(section)

  in_test_app(
    "config/i18n-tasks.yml" => {"base_locale" => "en", "locales" => ["en"]}.merge(readme_config).to_yaml,
    "config/locales/en.yml" => {"en" => {}}.to_yaml,
    "app/javascript/a.js" => <<~JS,
      i18n.t("js.lower"); i18n.translate("js.translate"); window.I18n.t("js.window"); I18n.t("js.upper");
      myI18n.t("js.my_upper"); myi18n.t("js.my_lower"); my_i18n.t("js.snake"); foo.t("js.foo");
    JS
    "app/javascript/b.jsx" => 'const x = <p>{i18n.t("jsx.lower")}</p>;',
    "app/javascript/c.ts" => 'const x: string = i18n.t("ts.lower");',
    "app/javascript/d.tsx" => 'const x = <p>{i18n.t("tsx.lower")}</p>;',
    "app/javascript/e.mjs" => 'export const x = i18n.t("mjs.lower");',
    "app/javascript/g.cjs" => 'module.exports = i18n.t("cjs.lower");',
    "app/javascript/f.vue" => '<template><p>{{ i18n.t("vue.lower") }}</p></template>',
    "app/views/a.html.haml" => "= t 'haml.plain'\n= i18n.t 'haml.lower'\n",
    "app/models/a.rb" => "I18n.t('rb.upper')\n"
  )

  it "finds i18n.t in JavaScript, and only the default calls elsewhere" do
    used = I18n::Tasks::BaseTask.new.used_in_source_tree.key_names.map { |k| k.to_s.delete_prefix("used.") }
    expect(used).to match_array(%w[
      js.lower js.translate js.window js.upper js.my_upper jsx.lower ts.lower tsx.lower mjs.lower cjs.lower vue.lower
      haml.plain rb.upper
    ])
  end
end
