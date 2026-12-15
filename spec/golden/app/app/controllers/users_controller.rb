class UsersController
  def index
    flash[:notice] = t("users.flash.done")
  end

  def show(kind)
    # a dynamic key: only `unused --no-strict` counts the `unused.*` keys as used
    t("unused.#{kind}")
  end
end
