class User
  def label
    I18n.t("a", x: 1) + I18n.t("items", count: 2) + I18n.t("link") + I18n.t("same") + I18n.t("reserved")
  end

  def size
    I18n.t("size") + I18n.t("with_default", default: "Fallback text")
  end
end
