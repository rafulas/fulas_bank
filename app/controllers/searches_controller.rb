# Fulas Bank: «Buscar» (AppSearch), in a dialog from the top bar or with
# ⌘K / Ctrl+K. Each keystroke reloads only the results frame.
class SearchesController < ApplicationController
  def show
    @search = AppSearch.new(Current.family, user: Current.user, query: params[:q])
    @breadcrumbs = [ [ t("breadcrumbs.home"), root_path ], [ t(".title"), nil ] ]
  end
end
