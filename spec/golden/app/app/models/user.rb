class User
  def label
    I18n.t("a", x: 1) + I18n.t("items", count: 2) + I18n.t("link") + I18n.t("same") + I18n.t("reserved")
  end
end
