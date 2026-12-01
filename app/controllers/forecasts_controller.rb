# The Forecast page: the expected balance of the everyday accounts up to any
# date (five years by default), from today's balances, the recurring
# movements, the one-off movements the user expects and, optionally, the
# usual variable spending; with the table of every expected line, which the
# user can edit.
class ForecastsController < ApplicationController
  include ForecastBuilding

  # Shortcuts for the end date; any other date can be typed in.
  PERIODS = { "1m" => 1, "3m" => 3, "6m" => 6, "1y" => 12, "2y" => 24, "5y" => 60 }.freeze
  DEFAULT_PERIOD = "5y"

  # Fulas Bank: each loan's instalment, kept in step with the loan (and a
  # loan paid twice, by its own movement and by one from the bank, merged).
  before_action :sync_loan_installments, only: %i[show table]
  before_action :build_forecast, except: %i[update_columns update_variable_accounts update_variable_category]

  def show
  end

  # Fulas Bank: the table on the page, in its own frame, loaded once the
  # summary and the chart are shown: drawing it is most of the page's work.
  def ledger
    @open_months = open_months
    @focus_month = month_param(params[:focus])
  end

  # Fulas Bank: what is left of this month's "Gastos varios", line by line,
  # on the page (Forecast::MonthRemaining), in its own frame like the table.
  def month
    @month = Date.current.beginning_of_month
    @remaining = @forecast.month_remaining
    @breakdown = Forecast::VariableBreakdown.new(Current.family, accounts: @forecast.variable_accounts, month: @month,
                                                 plan: variable_plan)
  end

  # The table on its own, in a wide dialog, to see every column at once.
  def table
    @open_months = open_months
    @focus_month = month_param(params[:focus])
  end

  # Fulas Bank: "Editar tabla": the accounts shown as columns and the group
  # each one adds up in (cash, savings and investments, or none).
  def edit_columns
  end

  def update_columns
    accounts = forecast_accounts
    shown = Array(params[:shown]).map(&:to_s)
    # Every account gets a value, so a group set before is always replaced.
    groups = accounts.to_h do |account|
      chosen = params.dig(:groups, account.id).to_s
      [ account.id, Forecast::GROUPS.include?(chosen) ? chosen : Forecast.default_group(account) ]
    end

    Current.user.update_dashboard_preferences(
      Forecast::HIDDEN_COLUMNS_PREFERENCE => accounts.map(&:id).reject { |id| shown.include?(id) },
      Forecast::COLUMN_GROUPS_PREFERENCE => groups
    )

    redirect_back_or_to forecast_path, notice: t(".success")
  end

  # Fulas Bank: «Ver cálculo» of a month's "Gastos varios": the months
  # averaged, the categories behind them and, for one category, its
  # movements; and which accounts count.
  def variable
    @month = variable_month
    @breakdown = Forecast::VariableBreakdown.new(Current.family, accounts: @forecast.variable_accounts, month: @month,
                                                 plan: variable_plan)
    # Fulas Bank: this month shows what is left, line by line.
    @remaining = @forecast.month_remaining if @month == Date.current.beginning_of_month
    if params[:category].present?
      @line = @remaining&.line(params[:category])
      @category_row = @breakdown.category_row(params[:category]) unless @line
    end
    @variable_candidates = @forecast.counted_accounts + @forecast.card_accounts
  end

  def update_variable_accounts
    candidates = forecast_accounts + card_accounts
    counted = Array(params[:counted]).map(&:to_s)

    Current.user.update_dashboard_preferences(
      Forecast::VARIABLE_EXCLUDED_PREFERENCE => candidates.map { |account| account.id.to_s }.reject { |id| counted.include?(id) }
    )

    redirect_back_or_to forecast_path, notice: t(".success")
  end

  # Fulas Bank: from «Ver cálculo», a category left out of "Gastos varios"
  # or brought back, or planned for one month (or its plan removed).
  def update_variable_category
    category = Current.family.categories.find(params[:category_id])
    month = variable_month
    plan = variable_plan

    case params[:op]
    when "budget" then update_month_budget(category, month)
    when "exclude" then plan.exclude!(category.id)
    when "include" then plan.include!(category.id)
    when "plan" then plan.plan!(month, category.id, planned_amount)
    when "unplan" then plan.unplan!(month, category.id)
    end

    redirect_to variable_forecast_path(month: month.iso8601, category: params[:return_category].presence),
                notice: t(".success")
  end

  # Fulas Bank: what is left of a line of this month: "No gastaré más" (zero),
  # another figure, or back to the calculation. What was spent so far is taken
  # from the app, not from the form.
  def update_month_remaining
    month = Date.current.beginning_of_month
    line = @forecast.month_remaining.line(params[:line])
    return head :not_found unless line

    plan = variable_plan

    if params[:op] == "reset"
      plan.clear_remaining!(month, line.key)
      # A category planned for the month goes back to its usual figure too.
      plan.unplan!(month, line.category.id) if line.plan
    else
      plan.set_remaining!(month, line.key, amount: planned_amount, spent: line.spent)
    end

    redirect_to variable_forecast_path(month: month.iso8601), notice: t(".success")
  end

  # Fulas Bank: the budgets of the next five years, each month with its own
  # amounts, from the forecast (Forecast::BudgetPlanner). From then on the
  # forecast follows them.
  def create_budgets
    months = Forecast::BudgetPlanner.new(Current.family, user: Current.user, accounts: @forecast.variable_accounts).apply!
    redirect_to month_plan_path(month: Date.current.next_month.strftime("%Y-%m")), notice: t(".success", count: months)
  end

  private
    # A category in a budget with an amount that month: what is typed is the
    # budget's variable part, so that month's amount becomes it plus the
    # recurring payments of the budget's categories.
    def update_month_budget(category, month)
      source = Forecast::BudgetSource.for_plan(variable_plan)
      group = source.find_group(params[:budget_group_id]) || source.group_for(category)
      return unless group

      group.set_month_limit!(month, (planned_amount + source.recurring_of(group, month)).ceil)
    end

    # An amount typed as «1.234,56» or «1234.56».
    def planned_amount
      raw = params[:amount].to_s.strip.delete(" €")
      raw = raw.delete(".").tr(",", ".") if raw.include?(",")
      BigDecimal(raw.presence || "0").abs
    rescue ArgumentError
      0.to_d
    end

    def build_forecast
      @accounts = forecast_accounts
      @period = params[:until].present? ? nil : (PERIODS.key?(params[:period]) ? params[:period] : DEFAULT_PERIOD)
      @through = custom_date || (Date.current >> PERIODS.fetch(@period || DEFAULT_PERIOD))
      @include_variable = params[:variable] != "0"
      @account = @accounts.find { |account| account.id == params[:account_id] }
      @main_account = main_account
      @cushion = cushion

      @forecast = build_forecast_for(accounts: @accounts, through: @through, main_account: @main_account,
                                     include_variable: @include_variable)
      @hidden_columns = Array(Current.user.preferences&.dig(Forecast::HIDDEN_COLUMNS_PREFERENCE))
    end

    # The account where the monthly variable spending and the card charges
    # are expected. Choosing one in the form keeps it for next time.
    def main_account
      chosen = @accounts.find { |account| account.id == params[:main_account_id].to_s } if params[:main_account_id].present?
      if chosen
        Current.user.update_dashboard_preferences(Forecast::MAIN_ACCOUNT_PREFERENCE => chosen.id)
        return chosen
      end

      saved_main_account(@accounts)
    end

    # The least the main account should have. Typing it in the form keeps it
    # for next time; leaving it empty removes it.
    def cushion
      if params.key?(:cushion)
        value = params[:cushion].to_s.tr(",", ".").presence&.to_d
        value = nil unless value&.positive?
        Current.user.update_dashboard_preferences(Forecast::CUSHION_PREFERENCE => value&.to_s("F"))
        return value
      end

      Current.user.preferences&.dig(Forecast::CUSHION_PREFERENCE).presence&.to_d
    end

    # Fulas Bank: the folded months the user opened in the table.
    def open_months
      Array(params[:open]).filter_map { |value| month_param(value) }.uniq
    end

    # A month given as «2028-03», or nil.
    def month_param(value)
      Date.strptime(value.to_s, "%Y-%m")
    rescue Date::Error
      nil
    end

    # The month asked for in «Ver cálculo», this month by default.
    def variable_month
      Date.iso8601(params[:month].to_s).beginning_of_month
    rescue Date::Error
      Date.current.beginning_of_month
    end

    # A date typed in the form, never before tomorrow.
    def custom_date
      date = Date.iso8601(params[:until].to_s)
      [ date, Date.current + 1 ].max
    rescue Date::Error
      nil
    end
end
