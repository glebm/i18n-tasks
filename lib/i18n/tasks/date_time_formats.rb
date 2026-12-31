# frozen_string_literal: true

module I18n::Tasks
  # The keys that `I18n.l(value, format: :short)` reads: `time.formats.short` for a Time or DateTime, and
  # `date.formats.short` for a Date. The source rarely tells which one the value is, so a call may read both.
  module DateTimeFormats
    # The locale files of Rails and rails-i18n have these for dates and times.
    PROVIDED_FORMATS = %w[default short long].freeze

    # Key patterns that no code of the app has to mention: I18n uses the names of months and days, `am` and `pm` for
    # formats such as `%B` and `%p`, and `default` without a `format:`. Rails uses `long` in `time_tag`, `date.order` in
    # `date_select`, and the `datetime` keys in `time_ago_in_words`, `relative_time_in_words` and the prompts of `date_select`.
    USED_BY_LIBRARIES = %w[
      date.{day_names,abbr_day_names,month_names,abbr_month_names,order}
      time.{am,pm}
      {date,time}.formats.{default,long}
      datetime.{distance_in_words,prompts,relative}.*
    ].freeze

    # @param format [String] e.g. "short"
    # @return [Array<String>] Times are more common in Rails apps, so a missing format is reported as one.
    def self.keys(format)
      ["time.formats.#{format}", "date.formats.#{format}"]
    end

    PROVIDED_KEYS = PROVIDED_FORMATS.map { |format| keys(format) }.freeze
    private_constant :PROVIDED_KEYS

    # @param candidate_keys [Array<String>, nil] of an occurrence
    # @return [Boolean] whether it is a call with a format that Rails provides. Not `t("date.formats.short")`.
    def self.provided?(candidate_keys)
      PROVIDED_KEYS.include?(candidate_keys)
    end
  end
end
