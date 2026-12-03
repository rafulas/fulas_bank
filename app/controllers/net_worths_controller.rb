# Fulas Bank: the «Patrimonio» screen: the net worth and how it moved, and
# what the family has and owes by kind of account, with each group's share
# (the balance sheet Inicio shows, on a screen of its own).
#
# Its periods are its own (Mes · Año · Todo, a year by default): a net worth
# moves slowly, and the shared period a few days into a month drew a chart of
# three points.
class NetWorthsController < ApplicationController
  PERIODS = %w[mes ano todo].freeze

  def show
    @balance_sheet = Current.family.balance_sheet
    @range = PERIODS.include?(params[:periodo]) ? params[:periodo] : "ano"
    @period = case @range
    when "mes" then Period.current_month_for(Current.family)
    when "todo" then Period.from_key("all_time")
    else Period.from_key("last_365_days")
    end
    @breadcrumbs = [ [ t("breadcrumbs.home"), root_path ], [ t(".title"), nil ] ]
  end
end
