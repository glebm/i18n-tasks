# frozen_string_literal: true

module I18n::Tasks
  module StringInterpolation
    module_function

    def interpolate_soft(s, t = {})
      return s unless s

      values = t.to_h { |k, v| ["%{#{k}}", v] }
      s.gsub(/%\{[^}]*\}/) { |pat| values.key?(pat) ? values[pat].to_s : pat }
    end
  end
end
