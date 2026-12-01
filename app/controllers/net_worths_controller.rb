# Fulas Bank: the «Patrimonio» screen: the net worth and how it moved, and
# what the family has and owes by kind of account, with each group's share
# (the balance sheet Inicio shows, on a screen of its own).
class NetWorthsController < ApplicationController
  include Periodable

  def show
    @balance_sheet = Current.family.balance_sheet
    @breadcrumbs = [ [ t("breadcrumbs.home"), root_path ], [ t(".title"), nil ] ]
  end
end
