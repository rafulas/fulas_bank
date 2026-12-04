require "test_helper"

class ForecastsControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in @user = users(:family_admin)
  end

  test "shows the forecast for the default period" do
    get forecast_url

    assert_response :success
    # Fulas Bank: the chart is drawn on the page, with its axis.
    assert_select "#forecast-chart svg polyline"
  end

  test "Fulas Bank: this month's variable spending is on the page, in its own frame" do
    get forecast_url

    assert_select "turbo-frame#forecast_month[src='#{month_forecast_path}']"

    get month_forecast_url, headers: { "Turbo-Frame" => "forecast_month" }

    assert_response :success
    assert_select "turbo-frame#forecast_month a[href='#{variable_forecast_path(month: Date.current.beginning_of_month.iso8601)}']"
  end

  test "Fulas Bank: without the variable spending there is no frame for it" do
    get forecast_url(variable: "0")

    assert_select "turbo-frame#forecast_month", count: 0
  end

  test "Fulas Bank: periods in one control, how to read the table and each account's balance folded" do
    get forecast_url

    assert_response :success
    assert_select "a[aria-current='true']", text: I18n.t("forecasts.show.periods.5y")
    assert_select "details summary", text: /#{Regexp.escape(I18n.t("forecasts.show.accounts_fold", count: 1).sub(/\(.*/, ""))}/

    get ledger_forecast_url, headers: { "Turbo-Frame" => "forecast_ledger" }
    assert_select "details summary", text: /#{I18n.t("forecasts.table.how_to_read")}/
  end

  test "keeps the cushion and warns when the main account would drop below it" do
    get forecast_url(cushion: "999999999")

    assert_response :success
    assert_equal "999999999.0", @user.reload.preferences[Forecast::CUSHION_PREFERENCE]
    assert_select "input[name='cushion'][value='999999999']"
    warning = I18n.t("forecasts.show.cushion_breached_short", locale: @user.locale.presence || I18n.default_locale)
    assert_match ERB::Util.html_escape(warning.split(/%\{\w+\}/).max_by(&:size)), response.body

    get forecast_url(cushion: "")
    assert_nil @user.reload.preferences[Forecast::CUSHION_PREFERENCE]
  end

  test "shows one account up to a typed date, without the variable spending" do
    get forecast_url(account_id: accounts(:depository).id, until: (Date.current + 2.years).iso8601, variable: "0")

    assert_response :success
    assert_select "option[value='#{accounts(:depository).id}'][selected]"
  end

  test "adds, edits and deletes an expected one-off movement" do
    assert_difference -> { @user.family.forecast_items.count } => 1 do
      post forecast_items_url, params: {
        forecast_item: { name: "Devolución renta", nature: "inflow", amount: "450", date: (Date.current + 20).iso8601, account_id: accounts(:depository).id }
      }
    end
    assert_redirected_to forecast_url

    item = @user.family.forecast_items.last
    assert_equal "USD", item.currency

    patch forecast_item_url(item), params: { forecast_item: { amount: "500" } }
    assert_equal BigDecimal("500"), item.reload.amount

    assert_difference -> { @user.family.forecast_items.count } => -1 do
      delete forecast_item_url(item)
    end
  end

  test "adds an expected transfer between two accounts, and drops its destination when it stops being one" do
    post forecast_items_url, params: {
      forecast_item: { name: "Traspaso a inversión", nature: "transfer", amount: "100", date: (Date.current + 5).iso8601,
                       account_id: accounts(:depository).id, destination_account_id: accounts(:investment).id }
    }
    assert_redirected_to forecast_url

    item = @user.family.forecast_items.last
    assert item.transfer?
    assert_equal accounts(:investment), item.destination_account

    patch forecast_item_url(item), params: { forecast_item: { nature: "outflow" } }
    assert_nil item.reload.destination_account_id
  end

  test "a transfer needs another of the forecast's accounts to go to" do
    assert_no_difference -> { ForecastItem.count } do
      post forecast_items_url, params: {
        forecast_item: { name: "Traspaso", nature: "transfer", amount: "100", date: (Date.current + 5).iso8601,
                         account_id: accounts(:depository).id, destination_account_id: accounts(:vehicle).id }
      }
    end
    assert_response :unprocessable_entity

    assert_no_difference -> { ForecastItem.count } do
      post forecast_items_url, params: {
        forecast_item: { name: "Traspaso", nature: "transfer", amount: "100", date: (Date.current + 5).iso8601,
                         account_id: accounts(:depository).id, destination_account_id: accounts(:depository).id }
      }
    end
    assert_response :unprocessable_entity
  end

  test "rejects an account outside the forecast" do
    assert_no_difference -> { ForecastItem.count } do
      post forecast_items_url, params: {
        forecast_item: { name: "Coche", nature: "outflow", amount: "100", date: (Date.current + 5).iso8601, account_id: accounts(:vehicle).id }
      }
    end

    assert_response :unprocessable_entity
  end

  test "lists every expected line by month, with a way to edit it" do
    series = @user.family.recurring_transactions.create!(
      account: accounts(:depository), name: "Seguro vida", amount: 47, currency: "USD", expected_day_of_month: 24,
      status: "active", manual: true, bill_type: "bill", last_occurrence_date: Date.current, next_expected_date: Date.current
    )

    get forecast_url(account_id: accounts(:depository).id, period: "6m")

    assert_response :success
    # Fulas Bank: the table comes in its own frame, loaded after the page.
    assert_select "turbo-frame#forecast_ledger[src*='#{ledger_forecast_path}']"

    get ledger_forecast_url(account_id: accounts(:depository).id, period: "6m")

    assert_response :success
    # Fulas Bank: on the page, a list that fits an iPad (the full table is in «Ampliar»).
    assert_select "turbo-frame#forecast_ledger #forecast-ledger-list"
    assert_match "Seguro vida", response.body
    assert_select "a[href*='#{edit_forecast_adjustment_path}'][href*='#{CGI.escape("recurring:#{series.id}")}']", minimum: 1
    # Each line shows its date and a pencil to change it; lines are added from the table too.
    assert_select "#forecast-ledger-list a[aria-label='#{I18n.t("forecasts.table.edit")}']", minimum: 1
    assert_select "a[href='#{new_forecast_item_path}']"
    # What goes out is in red, at normal weight.
    assert_select "#forecast-ledger-list p.text-destructive:not(.font-semibold)", minimum: 1

    # With every account, the column titles stay on screen while scrolling.
    get ledger_forecast_url(period: "6m")
    assert_select "#forecast-ledger-list [data-testid='forecast-ledger-head'].sticky"
  end

  test "folds the months after the first year until one is opened" do
    @user.family.recurring_transactions.create!(
      account: accounts(:depository), name: "Seguro vida", amount: 47, currency: "USD", expected_day_of_month: 24,
      status: "active", manual: true, bill_type: "bill", last_occurrence_date: Date.current, next_expected_date: Date.current
    )
    later = Date.current.beginning_of_month >> (Forecast::DETAILED_MONTHS + 2)

    get ledger_forecast_url(account_id: accounts(:depository).id, period: "5y")

    assert_response :success
    assert_select "a[data-forecast-month='#{later.strftime("%Y-%m")}'][aria-expanded='false']"
    assert_select "a[href*='#{edit_forecast_adjustment_path}'][href*='date=#{later.strftime("%Y-%m")}']", count: 0

    get ledger_forecast_url(account_id: accounts(:depository).id, period: "5y", open: [ later.strftime("%Y-%m") ], focus: later.strftime("%Y-%m"))

    assert_response :success
    assert_select "a[data-forecast-month='#{later.strftime("%Y-%m")}'][aria-expanded='true']"
    assert_select "a[href*='#{edit_forecast_adjustment_path}'][href*='date=#{later.strftime("%Y-%m")}']", minimum: 1
    assert_select "[data-forecast-ledger-focus-value='#{later.strftime("%Y-%m")}']"
  end

  test "changes, leaves out and brings back a line the app works out" do
    series = @user.family.recurring_transactions.create!(
      account: accounts(:depository), name: "Seguro vida", amount: 47, currency: "USD", expected_day_of_month: 24,
      status: "active", manual: true, bill_type: "bill", last_occurrence_date: Date.current, next_expected_date: Date.current
    )
    key = ForecastAdjustment.recurring_key(series, Date.current + 40)

    get edit_forecast_adjustment_url(key: key, date: (Date.current + 40).iso8601, amount: "47", name: "Seguro vida")
    assert_response :success
    assert_select "input[name='forecast_adjustment[name]'][value='Seguro vida']"

    patch forecast_adjustment_url, params: { forecast_adjustment: { key: key, amount: "52", name: "Seguro vida 2027", skipped: "0" } }
    assert_redirected_to forecast_url
    adjustment = @user.family.forecast_adjustments.find_by!(key: key)
    assert_equal [ BigDecimal("52"), "Seguro vida 2027", false ], [ adjustment.amount, adjustment.name, adjustment.skipped ]

    patch forecast_adjustment_url, params: { forecast_adjustment: { key: key, skipped: "1" } }
    assert adjustment.reload.skipped

    assert_difference -> { @user.family.forecast_adjustments.count } => -1 do
      delete forecast_adjustment_url(key: key)
    end
  end

  test "rejects a line of someone else's series or a malformed key" do
    other_key = "recurring:#{SecureRandom.uuid}:2026-12-01"

    assert_no_difference -> { ForecastAdjustment.count } do
      patch forecast_adjustment_url, params: { forecast_adjustment: { key: other_key, amount: "10" } }
    end

    get edit_forecast_adjustment_url(key: "recurring:../../etc")
    assert_response :not_found
  end

  test "remembers the main account chosen" do
    other = @user.family.accounts.create!(name: "Ahorro", balance: 100, currency: "USD", accountable: Depository.new, owner: @user)

    get forecast_url(main_account_id: other.id)
    assert_response :success
    assert_equal other.id, @user.reload.preferences[Forecast::MAIN_ACCOUNT_PREFERENCE]

    get forecast_url
    assert_select "select[name='main_account_id'] option[selected][value='#{other.id}']"
  end

  test "«Ver cálculo» shows how the variable spending is worked out and which accounts count" do
    checking = accounts(:depository)
    category = categories(:food_and_drink)
    entry = checking.entries.create!(date: Date.current.prev_month.beginning_of_month + 4, amount: 42, currency: checking.currency,
                                     name: "Cervecería", entryable: Transaction.new(category: category))

    get variable_forecast_url(month: Date.current.next_month.beginning_of_month.iso8601), headers: { "Turbo-Frame" => "modal" }
    assert_response :success
    assert_select "a[href=?]", variable_forecast_path(month: Date.current.next_month.beginning_of_month.iso8601, category: category.id)
    assert_select "input[name='counted[]'][value=?]", checking.id

    get variable_forecast_url(month: Date.current.next_month.beginning_of_month.iso8601, category: category.id), headers: { "Turbo-Frame" => "modal" }
    assert_response :success
    assert_select "a[href=?]", entry_path(entry)

    patch variable_accounts_forecast_url, params: { counted: [ checking.id ] }
    assert_redirected_to forecast_url
    excluded = @user.reload.preferences[Forecast::VARIABLE_EXCLUDED_PREFERENCE]
    assert_not_includes excluded, checking.id
    assert_includes excluded, accounts(:credit_card).id
  end

  test "plans a category for one month and leaves another out of the variable spending" do
    checking = accounts(:depository)
    category = categories(:food_and_drink)
    month = Date.current.next_month.beginning_of_month
    checking.entries.create!(date: Date.current.prev_month.beginning_of_month + 4, amount: 42, currency: checking.currency,
                             name: "Cervecería", entryable: Transaction.new(category: category))

    get variable_forecast_url(month: month.iso8601, category: category.id), headers: { "Turbo-Frame" => "modal" }
    assert_response :success
    assert_select "form[action=?] input[name='amount']", variable_category_forecast_path

    patch variable_category_forecast_url, params: { category_id: category.id, op: "plan", month: month.iso8601, amount: "12,50", return_category: category.id }
    assert_redirected_to variable_forecast_url(month: month.iso8601, category: category.id)
    plan = Forecast::VariablePlan.new(@user.family, user: @user.reload).plan_for(month, category.id)
    assert_equal BigDecimal("12.5"), plan.amount

    patch variable_category_forecast_url, params: { category_id: category.id, op: "unplan", month: month.iso8601 }
    assert_nil Forecast::VariablePlan.new(@user.family, user: @user.reload).plan_for(month, category.id)

    patch variable_category_forecast_url, params: { category_id: category.id, op: "exclude", month: month.iso8601 }
    assert Forecast::VariablePlan.new(@user.family, user: @user.reload).excluded?(category.id)

    get variable_forecast_url(month: month.iso8601), headers: { "Turbo-Frame" => "modal" }
    assert_response :success
    assert_select "a[href=?]", variable_forecast_path(month: month.iso8601, category: category.id), count: 0

    patch variable_category_forecast_url, params: { category_id: category.id, op: "include", month: month.iso8601 }
    assert_not Forecast::VariablePlan.new(@user.family, user: @user.reload).excluded?(category.id)
  end

  test "a category of another family cannot be planned" do
    other = Category.where.not(family_id: @user.family_id).first
    skip "no category of another family in the fixtures" unless other

    patch variable_category_forecast_url, params: { category_id: other.id, op: "exclude" }
    assert_response :not_found
  end

  test "creates the next five years' budgets from the forecast, and a budget set from «Ver cálculo» keeps its bills" do
    month = Date.current.next_month.beginning_of_month
    category = categories(:food_and_drink)
    group = @user.family.budget_groups.create!(name: "Comida")
    group.group_categories.create!(category: category)

    post budgets_forecast_url
    assert_redirected_to month_plan_url(month: month.strftime("%Y-%m"))

    group.set_limit_from!(month, 250)
    get variable_forecast_url(month: month.iso8601, category: category.id), headers: { "Turbo-Frame" => "modal" }
    assert_response :success

    patch variable_category_forecast_url, params: { category_id: category.id, budget_group_id: group.id, op: "budget", month: month.iso8601, amount: "180" }
    group.reload
    assert_equal BigDecimal("180"), group.limit_for(month)
    assert_equal BigDecimal("250"), group.limit_for(month.next_month), "only that month changes"
  end

  test "«Ver cálculo» of this month shows what is left, and a line can be closed and reopened" do
    checking = accounts(:depository)
    category = categories(:food_and_drink)
    month = Date.current.beginning_of_month
    group = @user.family.budget_groups.create!(name: "Comida")
    group.group_categories.create!(category: category)
    group.set_limit_from!(month, 600)
    checking.entries.create!(date: Date.current, amount: 45, currency: checking.currency,
                             name: "Cervecería", entryable: Transaction.new(category: category))
    key = "budget:#{group.id}"

    get variable_forecast_url(month: month.iso8601), headers: { "Turbo-Frame" => "modal" }
    assert_response :success
    assert_select "a[href=?]", variable_forecast_path(month: month.iso8601, category: key)

    get variable_forecast_url(month: month.iso8601, category: key), headers: { "Turbo-Frame" => "modal" }
    assert_response :success
    assert_select "form[action=?] input[name='amount']", month_remaining_forecast_path

    patch month_remaining_forecast_url, params: { line: key, amount: "0" }
    assert_redirected_to variable_forecast_url(month: month.iso8601)
    plan = Forecast::VariablePlan.new(@user.family, user: @user.reload)
    assert_equal 0, plan.remaining_for(month, key).amount

    patch month_remaining_forecast_url, params: { line: key, op: "reset" }
    assert_nil Forecast::VariablePlan.new(@user.family, user: @user.reload).remaining_for(month, key)

    patch month_remaining_forecast_url, params: { line: "budget:unknown", amount: "0" }
    assert_response :not_found
  end

  test "edits the table: hides an account's column and changes where it adds up" do
    checking = accounts(:depository)
    brokerage = accounts(:investment)

    get columns_forecast_url
    assert_response :success
    assert_select "select[name='groups[#{checking.id}]']"

    patch columns_forecast_url, params: { shown: [ checking.id ], groups: { checking.id => "cash", brokerage.id => "none" } }
    assert_redirected_to forecast_url

    preferences = @user.reload.preferences
    assert_includes preferences[Forecast::HIDDEN_COLUMNS_PREFERENCE], brokerage.id
    assert_not_includes preferences[Forecast::HIDDEN_COLUMNS_PREFERENCE], checking.id
    assert_equal "none", preferences[Forecast::COLUMN_GROUPS_PREFERENCE][brokerage.id]

    get table_forecast_url
    assert_response :success
    assert_select "th", text: I18n.t("forecasts.table.cash", locale: @user.locale.presence || I18n.default_locale)
    assert_select "th", text: brokerage.name, count: 0
  end
end
