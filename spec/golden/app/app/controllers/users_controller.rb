class UsersController
  def index
    flash[:notice] = t("users.flash.done")
  end
end
