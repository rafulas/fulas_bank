require "test_helper"

class ForecastTest < ActiveSupport::TestCase
  include EntriesTestHelper

  setup do
    @family = families(:dylan_family)
    @account = create_account("Forecast checking", Depository.new, balance: 1_000)
    # The fixture loan has no instalment, so only the tests that want a
    # loan's instalments get them.
    Loan.update_all(payment_amount: nil, term_months: nil)
  end

  test "adds a monthly bill for as long as asked, beyond the occurrences already scheduled" do
    create_series(@account, name: "Gimnasio", amount: 40)

    forecast = Forecast.new(@family, accounts: [ @account ], through: Date.current + 400, include_variable: false)
    flows = forecast.flows.select { |flow| flow.name == "Gimnasio" }

    assert_operator flows.size, :>=, 13
    assert_equal flows.map(&:date).uniq.size, flows.size, "no month is counted twice"
    assert flows.all? { |flow| flow.date > Date.current }
    assert_equal 1_000 - 40 * flows.size, forecast.balances_on(Date.current + 400)[@account].amount
  end

  test "expects the instalments of an insurance paid in custom instalments every year, in its account" do
    today = Date.new(2026, 10, 1)
    other = create_account("Otra cuenta", Depository.new, balance: 500)
    insurance = @family.insurances.create!(
      name: "Seguro Cupra", kind: "car", payment_frequency: "custom", payment_account: other,
      installments: [
        { "date" => "2026-09-01", "amount" => "150" },
        { "date" => "2026-10-16", "amount" => "150" },
        { "date" => "2026-11-30", "amount" => "150" }
      ]
    )

    forecast = Forecast.new(@family, accounts: [ @account, other ], through: Date.new(2027, 12, 31), include_variable: false, today: today)
    lines = forecast.flows.select { |flow| flow.source == :insurance }

    assert_equal [ Date.new(2026, 10, 16), Date.new(2026, 11, 30), Date.new(2027, 9, 1), Date.new(2027, 10, 16), Date.new(2027, 11, 30) ], lines.map(&:date)
    assert lines.all? { |flow| flow.account == other && flow.amount == 150 }
    assert_includes lines.first.name, "Seguro Cupra"
    assert_equal 500 - 150 * 5, forecast.balances_on(Date.new(2027, 12, 31))[other].amount

    # A change to one year's instalment, from the table, stays on that line.
    @family.forecast_adjustments.create!(key: ForecastAdjustment.insurance_key(insurance, Date.new(2027, 9, 1)), amount: 160)
    changed = Forecast.new(@family, accounts: [ @account, other ], through: Date.new(2027, 12, 31), include_variable: false, today: today)
                      .flows.find { |flow| flow.date == Date.new(2027, 9, 1) && flow.source == :insurance }
    assert_equal 160, changed.amount
  end

  test "an instalment already due but later than the last import is still expected, tomorrow" do
    today = Date.new(2026, 10, 20)
    create_transaction(account: @account, name: "Último movimiento importado", date: Date.new(2026, 10, 5), amount: 10)
    @family.insurances.create!(
      name: "Seguro Cupra", kind: "car", payment_frequency: "custom", payment_account: @account,
      installments: [
        { "date" => "2026-10-02", "amount" => "150" },
        { "date" => "2026-10-16", "amount" => "150" },
        { "date" => "2026-11-30", "amount" => "150" }
      ]
    )

    forecast = Forecast.new(@family, accounts: [ @account ], through: Date.new(2026, 12, 31), include_variable: false, today: today)
    lines = forecast.flows.select { |flow| flow.source == :insurance }

    # 2 October is before the last movement imported: taken as charged.
    # 16 October is after it: not imported yet, so it still has to go out.
    assert_equal [ today + 1, Date.new(2026, 11, 30) ], lines.map(&:date)
    assert_includes lines.first.name, I18n.l(Date.new(2026, 10, 16), format: "%d/%m")
    assert_equal lines.first.name, I18n.t("forecasts.overdue_line", name: I18n.t("forecasts.insurance_line", name: "Seguro Cupra", number: 2, count: 3), date: "16/10")
  end

  test "nothing overdue is expected for an account with nothing imported" do
    today = Date.new(2026, 10, 20)
    other = create_account("Sin movimientos", Depository.new, balance: 500)
    @family.insurances.create!(
      name: "Seguro hogar", kind: "home", payment_frequency: "custom", payment_account: other,
      installments: [ { "date" => "2026-10-16", "amount" => "80" } ]
    )

    forecast = Forecast.new(@family, accounts: [ other ], through: Date.new(2026, 12, 31), include_variable: false, today: today)

    assert_empty forecast.flows.select { |flow| flow.source == :insurance }
  end

  test "a policy paid every month is expected from its renewal day, unless a recurring movement pays it" do
    today = Date.new(2026, 10, 20)
    @family.insurances.create!(name: "Hogar", kind: "home", premium: 62, payment_frequency: "monthly",
                               renewal_date: Date.new(2026, 3, 5), payment_account: @account)

    forecast = Forecast.new(@family, accounts: [ @account ], through: Date.new(2027, 1, 31), include_variable: false, today: today)
    lines = forecast.flows.select { |flow| flow.source == :insurance }
    assert_equal [ Date.new(2026, 11, 5), Date.new(2026, 12, 5), Date.new(2027, 1, 5) ], lines.map(&:date)
    assert lines.all? { |flow| flow.amount == 62 && flow.name == "Hogar" }

    create_series(@account, name: "BBVA Seguros", amount: 62)
    forecast = Forecast.new(@family, accounts: [ @account ], through: Date.new(2027, 1, 31), include_variable: false, today: today)
    assert_empty forecast.flows.select { |flow| flow.source == :insurance }, "the recurring movement already pays it"
  end

  test "a policy that will not be renewed is not expected after it ends" do
    today = Date.new(2026, 10, 20)
    # Fulas Bank: on the day the test describes. Whether the renewal is still
    # ahead reads the real date, so from 2 Dec 2026 the next one moved a year.
    travel_to today do
      insurance = @family.insurances.create!(name: "Moto", kind: "motorcycle", premium: 100, payment_frequency: "quarterly",
                                             renewal_date: Date.new(2026, 12, 1), payment_account: @account)
      insurance.update!(renews: "0")
      assert_equal Date.new(2026, 12, 1), insurance.ends_on

      forecast = Forecast.new(@family, accounts: [ @account ], through: Date.new(2027, 12, 31), include_variable: false, today: today)
      assert_empty forecast.flows.select { |flow| flow.source == :insurance }
    end
  end

  test "each loan's instalment is expected every month on its day until it is paid off" do
    today = Date.new(2026, 10, 20)
    loan_account = create_account("Hipoteca BBVA", Loan.new(payment_amount: 1_629.63, payment_day: 1), balance: 400_000)
    # Saving the loan made its recurring movement (Loan::InstallmentSync); without
    # it, the forecast still expects the instalment from the loan itself.
    assert @family.recurring_transactions.exists?(loan_account: loan_account)
    @family.recurring_transactions.where(loan_account: loan_account).destroy_all

    forecast = Forecast.new(@family, accounts: [ @account ], through: Date.new(2027, 1, 31), include_variable: false, today: today)
    lines = forecast.flows.select { |flow| flow.source == :loan }

    assert_equal [ Date.new(2026, 11, 1), Date.new(2026, 12, 1), Date.new(2027, 1, 1) ], lines.map(&:date)
    assert lines.all? { |flow| flow.account == @account && flow.amount == BigDecimal("1629.63") }
    assert_includes lines.first.name, loan_account.name
  end

  test "a loan repaid early is not expected any more" do
    today = Date.new(2026, 10, 20)
    loan_account = create_account("Préstamo BBVA Boda", Loan.new(payment_amount: 303.57, payment_day: 19, term_months: 60,
                                                                start_date: Date.new(2024, 5, 28)), balance: 0)
    @family.recurring_transactions.where(loan_account: loan_account).destroy_all

    forecast = Forecast.new(@family, accounts: [ @account ], through: Date.new(2027, 1, 31), include_variable: false, today: today)

    assert_empty forecast.flows.select { |flow| flow.source == :loan }
  end

  test "each month's row starts from the balance the month begins with" do
    today = Date.new(2026, 10, 18)
    [ [ Date.new(2026, 10, 25), "outflow", 40 ], [ Date.new(2026, 11, 10), "outflow", 100 ], [ Date.new(2026, 12, 5), "inflow", 60 ] ].each do |date, nature, amount|
      @family.forecast_items.create!(account: @account, name: "Previsto", nature: nature, amount: amount, date: date)
    end

    forecast = Forecast.new(@family, accounts: [ @account ], through: Date.new(2026, 12, 31), include_variable: false, today: today)
    rows = forecast.table_rows(forecast.ledger)
    months = rows.select(&:month?)

    assert_equal [ Date.new(2026, 10, 1), Date.new(2026, 11, 1), Date.new(2026, 12, 1) ], months.map(&:month)
    # October starts from today's balance; the lines below take from it.
    assert_equal 1_000, months.first.balances[@account.id]
    assert_equal 1_000, months.first.total.amount
    assert_equal(-40, months.first.net.amount)
    # November starts from what is left after October.
    assert_equal 960, months.second.balances[@account.id]
    assert_equal 860, months.third.balances[@account.id]
    assert_equal 60, months.third.net.amount

    october_line = rows[rows.index(months.first) + 1]
    assert_equal 960, october_line.balances[@account.id]
  end

  test "folds the months after the first year, but those opened" do
    today = Date.new(2026, 10, 18)
    [ Date.new(2026, 11, 10), Date.new(2027, 11, 10), Date.new(2027, 12, 10) ].each do |date|
      @family.forecast_items.create!(account: @account, name: "Previsto", nature: "outflow", amount: 10, date: date)
    end

    forecast = Forecast.new(@family, accounts: [ @account ], through: Date.new(2027, 12, 31), include_variable: false, today: today)
    rows = forecast.table_rows(forecast.ledger, open_months: [ Date.new(2027, 12, 1) ])
    months = rows.select(&:month?).index_by(&:month)

    # The first twelve months, line by line.
    assert_not months[Date.new(2026, 11, 1)].folded
    assert_not forecast.foldable_month?(Date.new(2027, 9, 1))
    # November 2027 folded: its row, with its result and line count, and no line.
    assert months[Date.new(2027, 11, 1)].folded
    assert_equal 1, months[Date.new(2027, 11, 1)].lines
    assert_equal(-10, months[Date.new(2027, 11, 1)].net.amount)
    assert_not rows.any? { |row| !row.month? && row.flow.date.month == 11 && row.flow.date.year == 2027 }
    # December 2027 opened.
    assert_not months[Date.new(2027, 12, 1)].folded
    assert rows.any? { |row| !row.month? && row.flow.date == Date.new(2027, 12, 10) }
    # Without a list, every month line by line, as in the wide dialog before.
    assert forecast.table_rows(forecast.ledger).select(&:month?).none?(&:folded)
  end

  test "an expected movement whose day has passed waits for the bank's statement" do
    today = Date.new(2026, 10, 20)
    create_transaction(account: @account, name: "Último movimiento importado", date: Date.new(2026, 10, 10), amount: 10)
    item = @family.forecast_items.create!(account: @account, name: "Traspaso a ahorro", nature: "outflow", amount: 250,
                                          date: Date.new(2026, 10, 15))

    forecast = Forecast.new(@family, accounts: [ @account ], through: Date.new(2026, 11, 30), include_variable: false, today: today)
    line = forecast.flows.find { |flow| flow.record == item }

    assert_equal today + 1, line.date
    assert_includes line.name, "Traspaso a ahorro"
    assert_includes ForecastItem.where(id: item.id).pending(today: today), item

    # Once a statement with movements from that day on is imported, it is in the balance.
    create_transaction(account: @account, name: "Traspaso a ahorro", date: Date.new(2026, 10, 15), amount: 250)
    forecast = Forecast.new(@family, accounts: [ @account ], through: Date.new(2026, 11, 30), include_variable: false, today: today)

    assert_nil forecast.flows.find { |flow| flow.record == item }
    assert_empty ForecastItem.where(id: item.id).pending(today: today)
  end

  test "a loan already paid by a recurring movement is not expected twice" do
    today = Date.new(2026, 10, 20)
    create_account("Préstamo empresa", Loan.new(payment_amount: 1_150.00, payment_day: 16), balance: 250_000)
    create_series(@account, name: "Pago Préstamo empresa", amount: 1_150.00)

    forecast = Forecast.new(@family, accounts: [ @account ], through: Date.new(2027, 1, 31), include_variable: false, today: today)

    assert_empty forecast.flows.select { |flow| flow.source == :loan }
  end

  test "an insurance with no account set is expected in the main account, and only while in force" do
    insurance = @family.insurances.create!(
      name: "Seguro moto", kind: "motorcycle", payment_frequency: "custom",
      installments: [ { "date" => (Date.current + 5).iso8601, "amount" => "90" } ]
    )

    forecast = Forecast.new(@family, accounts: [ @account ], through: Date.current + 30, include_variable: false)
    assert_equal [ @account ], forecast.flows.select { |flow| flow.source == :insurance }.map(&:account)

    insurance.update!(active: false)
    forecast = Forecast.new(@family, accounts: [ @account ], through: Date.current + 30, include_variable: false)
    assert_empty forecast.flows.select { |flow| flow.source == :insurance }
  end

  test "splits the total into cash and savings, and leaves out the accounts set apart" do
    savings = create_account("Fondo", Investment.new, balance: 3_000)
    apart = create_account("Cuenta personal", Depository.new, balance: 200)

    forecast = Forecast.new(@family, accounts: [ @account, savings, apart ], through: Date.current + 10, include_variable: false,
                            column_groups: { apart.id => "none" })

    totals = forecast.group_totals({ @account.id => 1_000, savings.id => 3_000, apart.id => 200 })
    assert_equal 1_000, totals["cash"].amount
    assert_equal 3_000, totals["investment"].amount
    assert_equal 4_000, forecast.total_on(Date.current + 10).amount
  end

  test "warns of the first day the account drops below the cushion, and its lowest point" do
    @family.forecast_items.create!(account: @account, name: "Seguro coche", amount: 300, nature: "outflow", date: Date.current + 10)
    @family.forecast_items.create!(account: @account, name: "Viaje", amount: 500, nature: "outflow", date: Date.current + 20)
    @family.forecast_items.create!(account: @account, name: "Nómina", amount: 2_000, nature: "inflow", date: Date.current + 25)

    forecast = Forecast.new(@family, accounts: [ @account ], through: Date.current + 30, include_variable: false)

    assert_equal [ Date.current + 20, Money.new(200, @account.currency) ], forecast.first_below(@account, 500)
    assert_nil forecast.first_below(@account, 100)
    assert_equal [ Date.current + 20, Money.new(200, @account.currency) ], forecast.lowest_balance(@account)
  end

  test "a salary brings money in" do
    create_series(@account, name: "Nómina", amount: -2_000)

    forecast = Forecast.new(@family, accounts: [ @account ], through: Date.current + 31, include_variable: false)
    paydays = forecast.flows.count { |flow| flow.name == "Nómina" }

    assert_operator paydays, :>=, 1
    assert forecast.flows.all?(&:inflow?)
    assert_equal 1_000 + 2_000 * paydays, forecast.balances_on(Date.current + 31)[@account].amount
  end

  test "one-off movements count on their date" do
    @family.forecast_items.create!(account: @account, name: "Devolución renta", amount: 300, nature: "inflow", date: Date.current + 10)
    @family.forecast_items.create!(account: @account, name: "Viaje", amount: 500, nature: "outflow", date: Date.current + 20)

    forecast = Forecast.new(@family, accounts: [ @account ], through: Date.current + 30, include_variable: false)

    assert_equal 1_000, forecast.balances_on(Date.current + 9)[@account].amount
    assert_equal 1_300, forecast.balances_on(Date.current + 10)[@account].amount
    assert_equal 800, forecast.balances_on(Date.current + 30)[@account].amount
    assert_equal %i[planned planned], forecast.flows.map(&:source)
  end

  test "adds a variable spending line at the end of each month, and this month only what is still to come" do
    today = Date.new(2026, 10, 14)
    create_transaction(account: @account, name: "Supermercado", amount: 300, date: Date.new(2026, 9, 10))
    create_transaction(account: @account, name: "Cena", amount: 100, date: Date.new(2026, 10, 5))

    forecast = Forecast.new(@family, accounts: [ @account ], through: Date.new(2026, 12, 31), today: today)
    lines = forecast.flows.select { |flow| flow.source == :variable }

    assert_equal [ Date.new(2026, 10, 31), Date.new(2026, 11, 30), Date.new(2026, 12, 31) ], lines.map(&:date)
    assert_equal [ BigDecimal("200"), BigDecimal("300"), BigDecimal("300") ], lines.map(&:amount)
    assert_equal I18n.t("forecasts.variable_line", month: I18n.l(Date.new(2026, 11, 1), format: "%B %Y")), lines.second.name
    assert_equal 1_000 - 800, forecast.balances_on(Date.new(2026, 12, 31))[@account].amount

    without = Forecast.new(@family, accounts: [ @account ], through: Date.new(2026, 12, 31), include_variable: false, today: today)
    assert_empty without.flows
  end

  test "a line the user changes, leaves out or brings back" do
    create_series(@account, name: "Gimnasio", amount: 40)
    through = Date.current + 60
    first = Forecast.new(@family, accounts: [ @account ], through: through, include_variable: false).flows.first

    adjustment = @family.forecast_adjustments.create!(key: first.key, amount: 55, name: "Gimnasio nuevo", date: first.date + 1)
    changed = Forecast.new(@family, accounts: [ @account ], through: through, include_variable: false)
    line = changed.flows.find { |flow| flow.key == first.key }

    assert_equal [ BigDecimal("55"), "Gimnasio nuevo", first.date + 1, true ], [ line.amount, line.name, line.date, line.adjusted ]

    adjustment.update!(skipped: true)
    skipped = Forecast.new(@family, accounts: [ @account ], through: through, include_variable: false)

    assert skipped.flows.find { |flow| flow.key == first.key }.skipped
    assert_not_includes skipped.active_flows.map(&:key), first.key
    assert_equal 1_000 - 40 * skipped.active_flows.size, skipped.balances_on(through)[@account].amount

    adjustment.destroy!
    restored = Forecast.new(@family, accounts: [ @account ], through: through, include_variable: false)
    assert_equal first, restored.flows.first
  end

  test "the table carries the balance after each line" do
    @family.forecast_items.create!(account: @account, name: "Viaje", amount: 300, nature: "outflow", date: Date.current + 5)
    @family.forecast_items.create!(account: @account, name: "Devolución", amount: 100, nature: "inflow", date: Date.current + 9)

    forecast = Forecast.new(@family, accounts: [ @account ], through: Date.current + 30, include_variable: false)
    rows = forecast.ledger

    assert_equal [ 700, 800 ], rows.map { |row| row.balances[@account.id].to_i }
    assert_equal [ 700, 800 ], rows.map { |row| row.total.amount.to_i }
    assert_equal [ -300, 100 ], rows.map { |row| forecast.user_amount(row.flow).amount.to_i }
    assert rows.all? { |row| row.flow.record.is_a?(ForecastItem) }
  end

  test "a series that ends is not projected beyond its end" do
    series = create_series(@account, name: "Préstamo", amount: 100)
    series.update!(end_mode: "on_date", end_on: Date.current + 70)

    forecast = Forecast.new(@family, accounts: [ @account ], through: Date.current + 400, include_variable: false)
    dates = forecast.flows.select { |flow| flow.name == "Préstamo" }.map(&:date)

    assert dates.any?
    assert dates.all? { |date| date <= Date.current + 70 }
  end

  test "cards are not shown: their charges are expected in the main account, and paying them off is left out" do
    savings = create_account("Forecast savings", Depository.new, balance: 500)
    card = create_account("Forecast card", CreditCard.new, balance: 200)
    create_series(card, name: "Streaming", amount: 10)
    create_series(@account, name: "Pago tarjeta", amount: 300, destination_account: card)

    forecast = Forecast.new(@family, accounts: [ savings, @account, card ], card_accounts: [ card ], main_account: @account,
                            through: Date.current + 31, include_variable: false)
    charges = forecast.flows.select { |flow| flow.name == "Streaming" }

    assert_equal [ savings, @account ], forecast.accounts
    assert charges.any?
    assert charges.all? { |flow| flow.account == @account }
    assert_empty forecast.flows.select { |flow| flow.name == "Pago tarjeta" }
    assert_equal 1_000 - 10 * charges.size, forecast.balances_on(Date.current + 31)[@account].amount
  end

  test "the variable spending of every account and card is one line in the main account" do
    today = Date.new(2026, 10, 14)
    savings = create_account("Forecast savings", Depository.new, balance: 500)
    card = create_account("Forecast card", CreditCard.new, balance: 0)
    create_transaction(account: @account, name: "Súper", amount: 300, date: Date.new(2026, 9, 10))
    create_transaction(account: card, name: "Cena", amount: 100, date: Date.new(2026, 9, 12))

    forecast = Forecast.new(@family, accounts: [ savings, @account ], card_accounts: [ card ], main_account: savings,
                            through: Date.new(2026, 11, 30), today: today)
    lines = forecast.flows.select { |flow| flow.source == :variable }

    assert_equal [ savings, savings ], lines.map(&:account)
    assert_equal [ BigDecimal("400"), BigDecimal("400") ], lines.map(&:amount)
  end

  test "an account left out of the totals is left out of the variable spending too" do
    today = Date.new(2026, 10, 14)
    payslip = create_account("Cuenta Fake Nómina", Depository.new, balance: 0)
    create_transaction(account: @account, name: "Súper", amount: 300, date: Date.new(2026, 9, 10))
    # Deductions come in and go out of the pass-through account.
    create_transaction(account: payslip, name: "IRPF", amount: 900, date: Date.new(2026, 9, 19))

    forecast = Forecast.new(@family, accounts: [ @account, payslip ], main_account: @account,
                            through: Date.new(2026, 11, 30), today: today,
                            column_groups: { payslip.id => "none" })
    lines = forecast.flows.select { |flow| flow.source == :variable }

    assert_equal [ BigDecimal("300"), BigDecimal("300") ], lines.map(&:amount)
  end

  test "an account left out in «Ver cálculo» is left out of the variable spending" do
    today = Date.new(2026, 10, 14)
    payslip = create_account("Cuenta Fake Nómina", Depository.new, balance: 0)
    create_transaction(account: @account, name: "Súper", amount: 300, date: Date.new(2026, 9, 10))
    create_transaction(account: payslip, name: "Préstamo vivienda", amount: 1_200, date: Date.new(2026, 9, 19))

    forecast = Forecast.new(@family, accounts: [ @account, payslip ], main_account: @account,
                            through: Date.new(2026, 11, 30), today: today, variable_excluded_ids: [ payslip.id ])

    assert_equal [ @account ], forecast.variable_accounts
    assert_equal [ BigDecimal("300"), BigDecimal("300") ], forecast.flows.select { |flow| flow.source == :variable }.map(&:amount)
  end

  test "a pass-through account is left out until the user chooses" do
    today = Date.new(2026, 10, 14)
    payslip = create_account("Cuenta Fake Nómina", Depository.new, balance: 0)
    # The payslip deductions come in and go out again.
    create_transaction(account: payslip, name: "Nómina bruta", amount: -1_200, date: Date.new(2026, 9, 19))
    create_transaction(account: payslip, name: "Préstamo vivienda", amount: 1_200, date: Date.new(2026, 9, 19))

    user = users(:family_admin)
    assert_equal [ payslip.id ], Forecast.variable_excluded_ids(user, @family, [ @account, payslip ], today: today)

    user.update!(preferences: (user.preferences || {}).merge(Forecast::VARIABLE_EXCLUDED_PREFERENCE => []))
    assert_empty Forecast.variable_excluded_ids(user, @family, [ @account, payslip ], today: today)
  end

  test "the main account defaults to the first current account" do
    savings = create_account("Forecast savings", Depository.new, balance: 500)
    forecast = Forecast.new(@family, accounts: [ @account, savings ], through: Date.current + 31)

    assert_equal @account, forecast.main_account
  end

  test "the main account prefers a cuenta corriente over a savings account listed first" do
    savings = create_account("Ahorro", Depository.new(subtype: "savings"), balance: 500)
    checking = create_account("Nómina", Depository.new(subtype: "checking"), balance: 800)
    forecast = Forecast.new(@family, accounts: [ savings, checking ], through: Date.current + 31)

    assert_equal checking, forecast.main_account
  end

  test "an expected transfer leaves one account and reaches the other on its day" do
    savings = create_account("Forecast savings", Depository.new, balance: 0)
    item = @family.forecast_items.create!(account: @account, destination_account: savings, name: "Traspaso a ahorro", nature: "transfer",
                                          amount: 100, date: Date.current + 10)

    forecast = Forecast.new(@family, accounts: [ @account, savings ], through: Date.current + 30, include_variable: false)

    assert_equal [ @account, savings ], forecast.flows.select { |flow| flow.record == item }.map(&:account)
    assert_equal 900, forecast.balances_on(Date.current + 10)[@account].amount
    assert_equal 100, forecast.balances_on(Date.current + 10)[savings].amount
    assert_equal 1_000, forecast.total_on(Date.current + 30).amount
  end

  test "a recurring transfer leaves one account and reaches the other" do
    savings = create_account("Forecast savings", Depository.new, balance: 0)
    create_series(@account, name: "Ahorro mensual", amount: 100, destination_account: savings)

    forecast = Forecast.new(@family, accounts: [ @account, savings ], through: Date.current + 31, include_variable: false)
    months = forecast.flows.count { |flow| flow.account == savings }

    assert_operator months, :>=, 1
    assert_equal 100 * months, forecast.balances_on(Date.current + 31)[savings].amount
    assert_equal 1_000, forecast.total_on(Date.current + 31).amount
  end

  test "draws one point a week for long horizons" do
    forecast = Forecast.new(@family, accounts: [ @account ], through: Date.current + 5.years, include_variable: false)

    series = forecast.series
    assert_operator series.values.size, :<, 300
    assert_equal Date.current + 5.years, series.values.last.date
  end

  test "the debt plan's payments replace the loan's recurring payment from next month" do
    loan = create_account("Préstamo coche", Loan.new(interest_rate: 0, payment_amount: 100, payment_day: 5), balance: 1_000)
    series = create_series(@account, name: "Cuota coche", amount: 100)
    # The family's mortgage (a fixture) is left out, so only this loan counts.
    plan = @family.create_debt_plan!(feeds_forecast: true, loan_settings: {
      loan.id => { "recurring_transaction_id" => series.id }, accounts(:loan).id => { "excluded" => "1" }
    })
    plan.extra_payments.create!(date: (Date.current >> 2).beginning_of_month + 19, amount: 300, name: "Bonus")

    forecast = Forecast.new(@family, accounts: [ @account ], through: Date.current >> 12, include_variable: false,
                            debt_plan: plan.forecast_feed(users(:family_admin)))
    next_month = Date.current.next_month.beginning_of_month

    assert forecast.flows.none? { |flow| flow.name == "Cuota coche" && flow.date >= next_month }
    plan_lines = forecast.flows.select { |flow| flow.source == :debt_plan }
    assert_equal next_month + 4, plan_lines.first.date
    assert plan_lines.any? { |flow| flow.amount == 300 && flow.name.include?("Bonus") }
    assert_equal BigDecimal("1000"), plan_lines.sum(&:amount)
  end

  private
    def create_account(name, accountable, balance:)
      Account.create!(family: @family, owner: users(:family_admin), name: name, balance: balance, currency: "USD",
                      accountable: accountable, status: "active").reload
    end

    def create_series(account, name:, amount:, destination_account: nil)
      @family.recurring_transactions.create!(
        account: account, destination_account: destination_account, name: name, amount: amount,
        currency: "USD", expected_day_of_month: 15, status: "active", manual: true,
        bill_type: (destination_account ? nil : (amount.negative? ? "income" : "bill")), last_occurrence_date: Date.current,
        next_expected_date: Date.current
      )
    end
end
