# The expected balance of each everyday account (current accounts and credit
# cards) on every day from tomorrow up to a chosen date, and of all of them
# together, and the table of every expected movement behind it.
#
# It starts from today's balances and adds, line by line:
#   1. The recurring movements (salary, bills, mortgage, subscriptions...):
#      their pending payments already scheduled, and beyond those, as many as
#      their schedule produces up to the date, however far it is. A series
#      that ends (a loan, a plan with an end date) stops there.
#   2. The one-off movements the user typed in (ForecastItem), from the
#      Forecast or as a transaction dated after today. Fulas Bank: a
#      transfer between two accounts takes it out of one and into the other.
#   3. Optionally, one "Gastos varios" line a month per account with the
#      expected variable spending (see Forecast::VariableEstimate), on the last
#      day of the month. In the current month, only what is still to come.
#   4. When the debt plan feeds the forecast (DebtPlan::ForecastFeed), its
#      loan payments and one-off contributions, which replace the recurring
#      movements linked to the loans from next month on.
#   5. For a card with its statement days set (CreditCard::Cycle), what it
#      will charge for the purchases already made (the statement still open
#      and the last one if it has not been charged yet) on its payment day,
#      and the fees and instalments of its purchases paid in instalments
#      (CardFinancing), in the account it is paid from.
#   6. The instalments of the insurance policies paid in custom instalments
#      (Insurance#installment_charges_between), every year on the same days,
#      in the account they are charged to (a card's go to the main account).
#      Fulas Bank: a policy paid monthly, quarterly, twice or once a year
#      too, from its renewal day, unless a recurring movement already covers
#      it (one of about the same amount); and none after the day a policy
#      that will not be renewed ends.
#   7. Fulas Bank: the instalment of each loan (Préstamos), every month on
#      its payment day in the main account until it is paid off, unless a
#      recurring movement already pays it (towards the loan, or of about the
#      same amount) or the debt plan feeds the forecast.
#   8. Fulas Bank: the bonuses paid partly in shares (StockPlan): on the day
#      each year's shares are delivered, the bonus cash in the cash account
#      and the shares' value in the investment account; on the day they can
#      be sold, that value leaves the investment account for the cash one.
#
# Fulas Bank: statements are imported by hand, days or weeks late. A payment
# of 1 or 6 whose day has passed but is later than the last movement imported
# for its account has not reached the balance yet, so it is still expected:
# it goes on tomorrow, named with the day it was due ("vencía el 19/10"). One
# on or before that last movement is taken as charged (OVERDUE_LOOKBACK caps
# how far back this looks).
#
# The user can change the date, amount or name of a line of 1, 3 and 6, or leave
# it out, from the table; those changes are ForecastAdjustments, applied here
# by the line's key. A line left out is still listed (so it can be brought
# back) but does not count.
#
# Credit cards are not shown: what is spent on them is paid from the main
# account in the end. So a recurring charge on a card is expected in the
# main account, a recurring payment of the card itself is left out (it would
# count that spending twice), and the variable spending on cards goes into
# the main account's "Gastos varios" line.
#
# Amounts use the bank's convention, like entries: positive when money goes
# out of the account. An asset account loses it.
class Forecast
  # Current and savings accounts and investments: the ones the forecast shows.
  ACCOUNT_TYPES = %w[Depository Investment Crypto].freeze
  CARD_TYPES = %w[CreditCard].freeze
  MAIN_ACCOUNT_PREFERENCE = "forecast_main_account_id".freeze
  # Fulas Bank: the least the main account should ever have ("colchón").
  CUSHION_PREFERENCE = "forecast_cushion".freeze
  # Fulas Bank: the table's columns, set from "Editar tabla": the accounts
  # hidden, and the group each account adds up in.
  HIDDEN_COLUMNS_PREFERENCE = "forecast_hidden_columns".freeze
  COLUMN_GROUPS_PREFERENCE = "forecast_column_groups".freeze
  # Fulas Bank: the accounts left out of "Gastos varios", chosen in «Ver
  # cálculo». Unset, the pass-through accounts are left out (see
  # .pass_through_account_ids).
  VARIABLE_EXCLUDED_PREFERENCE = "forecast_variable_excluded_accounts".freeze

  # Fulas Bank: like the user's spreadsheet, the total is the cash (current
  # and savings accounts) plus the savings and investments (funds, shares).
  # An account can also be left out of the totals ("none"): it still has its
  # own column.
  GROUPS = %w[cash investment none].freeze

  # Fulas Bank: how far back a payment not imported yet is still expected.
  OVERDUE_LOOKBACK = 45.days

  # Fulas Bank: a recurring movement this close in amount to a loan
  # instalment or an insurance premium is taken as the one that pays it.
  SAME_AMOUNT_TOLERANCE = BigDecimal("0.03")

  # Above this many days the chart gets one point a week instead of one a day.
  DAILY_POINTS_LIMIT = 731

  # One expected movement. `key` identifies a line the app works out by itself
  # (recurring or variable) so the user's changes to it can be found again;
  # `record` is the ForecastItem behind a one-off line.
  #
  # Fulas Bank: `origin` is the id of what a line comes from (the recurring
  # series, or the loan's account for a loan or debt plan payment), so a
  # scenario can find the lines it changes (Scenario::Effect).
  Flow = Data.define(:date, :account, :amount, :name, :source, :key, :skipped, :adjusted, :record, :card, :origin) do
    def initialize(date:, account:, amount:, name:, source:, key: nil, skipped: false, adjusted: false, record: nil, card: nil, origin: nil)
      super
    end

    def inflow?
      amount.negative?
    end
  end

  # A line of the table with the balances right after it: each account's (in
  # its own currency and sign) and the total (in the family's currency).
  LedgerRow = Data.define(:flow, :balances, :total) do
    def month?
      false
    end
  end

  # The row opening a month in the table: the month's result (from the
  # user's side) and the balances it starts from. Fulas Bank: the balances
  # the month starts from (today's for this month, and for the next ones what
  # is left after the month before), so each line below adds to or takes
  # from them, as in the user's spreadsheet.
  #
  # Fulas Bank: `lines` is how many lines the month has, and `folded` says
  # they are left out of the table (see #table_rows).
  MonthRow = Data.define(:month, :net, :balances, :total, :lines, :folded) do
    def initialize(month:, net:, balances:, total:, lines: 0, folded: false)
      super
    end

    def month?
      true
    end
  end

  # Fulas Bank: the months shown line by line in the table; after them each
  # month is one row (its result and balances) until it is opened. Five years
  # of lines are thousands of rows, too many to draw at once.
  DETAILED_MONTHS = 12

  attr_reader :family, :accounts, :card_accounts, :main_account, :through, :include_variable, :today, :debt_plan, :column_groups,
              :variable_excluded_ids, :variable_plan, :scenario

  # `main_account` is where the monthly variable spending and the card
  # charges are expected (by default the first current account);
  # `card_accounts` are the cards whose spending ends up there.
  #
  # Fulas Bank: with a `scenario`, its changes are applied to the lines (see
  # Scenario::Effect).
  def initialize(family, accounts:, through:, include_variable: true, today: Date.current, main_account: nil, card_accounts: [], debt_plan: nil, column_groups: {}, variable_excluded_ids: [], variable_plan: nil, scenario: nil)
    @family = family
    @accounts = accounts.select { |account| ACCOUNT_TYPES.include?(account.accountable_type) }
    @card_accounts = card_accounts.select { |account| CARD_TYPES.include?(account.accountable_type) }
    @main_account = @accounts.find { |account| account == main_account } || self.class.default_main_account(@accounts)
    @through = [ through, today + 1 ].max
    @include_variable = include_variable
    @today = today
    @debt_plan = debt_plan
    @column_groups = (column_groups || {}).to_h.transform_keys(&:to_s)
    @variable_excluded_ids = Array(variable_excluded_ids).map(&:to_s)
    @variable_plan = variable_plan
    @scenario = scenario
  end

  # Fulas Bank: the accounts and cards whose spending makes "Gastos varios":
  # those that add up in the totals, and the cards, without the ones left
  # out in «Ver cálculo».
  def variable_accounts
    (counted_accounts + card_accounts).reject { |account| variable_excluded_ids.include?(account.id.to_s) }
  end

  # Fulas Bank: the accounts whose money comes in and goes out again, like
  # the one the payslip deductions pass through: no balance, and what came
  # in over the last year went out. Their spending has no income to match
  # in the forecast, so it would inflate "Gastos varios".
  def self.pass_through_account_ids(family, accounts, today: Date.current)
    candidates = accounts.select { |account| account.accountable_type == "Depository" && account.balance.to_d.abs < 0.01 }
    return [] if candidates.empty?

    family.entries
          .where(account_id: candidates.map(&:id), entryable_type: "Transaction", date: (today - 1.year)..today)
          .group(:account_id)
          .pluck(:account_id, Arel.sql("SUM(entries.amount)"), Arel.sql("SUM(CASE WHEN entries.amount > 0 THEN entries.amount ELSE 0 END)"))
          .filter_map { |account_id, net, spent| account_id if spent.to_d.positive? && net.to_d.abs < 1 }
  end

  # The accounts left out of "Gastos varios" for `user`: those chosen, or
  # the pass-through ones until a choice is made.
  def self.variable_excluded_ids(user, family, accounts, today: Date.current)
    chosen = user.preferences&.dig(VARIABLE_EXCLUDED_PREFERENCE)
    return Array(chosen).map(&:to_s) unless chosen.nil?

    pass_through_account_ids(family, accounts, today: today).map(&:to_s)
  end

  # Fulas Bank: "cash", "investment" or "none" (see GROUPS): what the user
  # chose in "Editar tabla", or by the kind of account.
  def group_for(account)
    chosen = column_groups[account.id.to_s]
    return chosen if GROUPS.include?(chosen)

    self.class.default_group(account)
  end

  def self.default_group(account)
    account.accountable_type == "Depository" ? "cash" : "investment"
  end

  # The accounts that add up in the totals.
  def counted_accounts
    @counted_accounts ||= accounts.reject { |account| group_for(account) == "none" }
  end

  # { "cash" => Money, "investment" => Money } for a row's balances, in the
  # family's currency.
  #
  # Fulas Bank: worked out once per row (the table asks for each group in
  # its own column), by the row's very balances hash.
  def group_totals(balances)
    @group_totals ||= {}.compare_by_identity
    @group_totals[balances] ||= %w[cash investment].index_with do |group|
      money(accounts.select { |account| group_for(account) == group }.sum { |account| net_worth_amount(account, balances[account.id]) })
    end
  end

  # Fulas Bank: the current account (cuenta corriente) where the payroll and
  # the card charges land, rather than the first cash account by name, which
  # could be a savings account.
  def self.default_main_account(accounts)
    depositories = accounts.select { |account| account.accountable_type == "Depository" }
    depositories.find { |account| account.subtype == "checking" } || depositories.first || accounts.first
  end

  def currency
    family.currency
  end

  # Fulas Bank: this month's variable spending still to come, line by line
  # (Forecast::MonthRemaining). Its total is this month's "Gastos varios".
  def month_remaining
    @month_remaining ||= Forecast::MonthRemaining.new(variable_estimate, pending_by_category: pending_recurring_by_category)
  end

  # Every expected movement by date, including the lines the user left out
  # (with `skipped`), which do not count in any balance. On the same day, the
  # month's variable spending goes last.
  def flows
    @flows ||= begin
      worked_out = measure(:recurrentes) { recurring_flows } + measure(:gastos_varios) { variable_flows } +
                   measure(:seguros) { insurance_flows + policy_flows } + measure(:prestamos) { loan_flows }
      own = measure(:puntuales) { planned_flows } + measure(:plan_deuda) { debt_plan_flows } + measure(:tarjetas) { card_flows } +
            measure(:acciones) { stock_plan_flows }
      list = measure(:ajustes) { adjusted(worked_out) } + own
      list = measure(:escenario) { Scenario::Effect.new(scenario, self).apply(list) } if scenario
      measure(:ordenar) do
        list.sort_by { |flow| [ flow.date, flow.source == :variable ? 1 : 0, flow.name.to_s ] }
      end
    end
  end

  # Fulas Bank: names a part of the work, for the [perf] line of the log
  # (PerformanceLog) when it is on; nothing otherwise.
  def measure(part, &block)
    ActiveSupport::Notifications.instrument("part.fulas", part: "forecast.#{part}", &block)
  end

  def active_flows
    @active_flows ||= flows.reject(&:skipped)
  end

  # The table: every line with the balances right after it. With an account,
  # only that account's lines (the balances still cover every account).
  def ledger(account: nil)
    flows
    measure(:tabla) { build_ledger(account) }
  end

  def build_ledger(account)
    balances = accounts.to_h { |each_account| [ each_account.id, each_account.balance.to_d ] }
    unassigned = 0

    rows = flows.map do |flow|
      unless flow.skipped
        if flow.account
          balances[flow.account.id] += sign_for(flow.account) * flow.amount
        else
          unassigned -= flow.amount
        end
      end

      total = counted_accounts.sum { |each_account| net_worth_amount(each_account, balances[each_account.id]) } + unassigned
      LedgerRow.new(flow: flow, balances: balances.dup, total: money(total))
    end

    account ? rows.select { |row| row.flow.account == account } : rows
  end
  private :build_ledger

  # The table's rows: each month's opening row, then its lines.
  #
  # Fulas Bank: with `open_months` (the months the user opened), a month
  # after the first DETAILED_MONTHS is folded, only its opening row, unless
  # it is one of them. Without it, every month shows its lines.
  def table_rows(ledger_rows, open_months: nil)
    measure(:filas_por_mes) { build_table_rows(ledger_rows, open_months) }
  end

  def build_table_rows(ledger_rows, open_months)
    ledger_rows.group_by { |row| row.flow.date.beginning_of_month }.flat_map do |month, month_rows|
      net = month_rows.reject { |row| row.flow.skipped }.sum(money(0)) { |row| user_amount(row.flow) }
      opening_day = [ month - 1, today ].max
      folded = folded_month?(month, open_months)
      opening = MonthRow.new(month: month, net: net, balances: raw_balances_on(opening_day), total: total_on(opening_day),
                             lines: month_rows.size, folded: folded)
      folded ? [ opening ] : [ opening ] + month_rows
    end
  end
  private :build_table_rows

  # Whether `month` can be folded: it comes after the months always shown
  # line by line.
  def foldable_month?(month)
    month >= today.beginning_of_month >> DETAILED_MONTHS
  end

  # A line's amount from the user's side, in the family's currency: income
  # positive, spending negative.
  def user_amount(flow)
    amount = flow.account ? to_family_currency(flow.amount, flow.account) : flow.amount
    money(-amount)
  end

  # { account => balance } on `date` (a Money in the account's currency).
  def balances_on(date)
    date = date.clamp(today, through)
    accounts.index_with { |account| Money.new(balance_of(account, date), account.currency) }
  end

  # The accounts that add up (see #group_for), in the family's currency: what is in the
  # current accounts minus what is owed on the cards.
  def total_on(date)
    date = date.clamp(today, through)
    money(counted_accounts.sum { |account| net_worth_amount(account, balance_of(account, date)) } + unassigned_until(date))
  end

  # The lowest expected total and when, to warn before money runs short. It
  # looks at every day with a line too, which the weekly chart may skip.
  def lowest_total
    flows
    measure(:punto_mas_bajo) { checked_dates.map { |date| [ date, total_on(date) ] }.min_by { |_, amount| amount.amount } }
  end

  # The first day `account` is expected to drop below `minimum` (in its own
  # currency), and its balance that day; nil when it never does. Like
  # #lowest_total, it looks at every day with a line.
  def first_below(account, minimum)
    return if account.nil? || minimum.nil?

    checked_dates.each do |date|
      balance = balance_of(account, date)
      return [ date, Money.new(balance, account.currency) ] if balance < minimum
    end

    nil
  end

  # The lowest expected balance of `account` and when.
  def lowest_balance(account)
    return if account.nil?

    date, balance = checked_dates.map { |day| [ day, balance_of(account, day) ] }.min_by { |_, amount| amount }
    [ date, Money.new(balance, account.currency) ]
  end

  # Fulas Bank: the active recurring series that pay `loan_account` (towards
  # it, or of about its instalment), as the forecast leaves its instalment to
  # them. Scenario::Effect stops them with a cancelled loan.
  def recurring_paying(loan_account)
    loan = loan_account.accountable
    payment = (loan.monthly_payment&.amount || loan.payment_amount).to_d
    recurring_in_force.select do |series|
      series.destination_account_id == loan_account.id || series.loan_account_id == loan_account.id ||
        (payment.positive? && (series.amount.to_d.abs - payment).abs <= payment * SAME_AMOUNT_TOLERANCE)
    end
  end

  # The first and last day a line can be on: tomorrow and the end date.
  def window
    (today + 1)..through
  end

  # A Series for the chart: the total, or one account's balance.
  def series(account: nil)
    flows
    measure(:grafica) { build_series(account) }
  end

  # Fulas Bank: [[date, amount]] for the Forecast page's chart: one point a
  # day (a week for long horizons), of `account`, or of the accounts that
  # add up, or only those of one `group` ("cash", without the investments).
  def chart_points(account: nil, group: nil)
    flows
    measure(:grafica) { build_chart_points(account, group) }
  end

  def build_chart_points(account, group)
    dates.map do |date|
      amount = if account
        balance_of(account, date)
      elsif group
        accounts.select { |each| group_for(each) == group }.sum { |each| net_worth_amount(each, balance_of(each, date)) }
      else
        total_on(date).amount
      end
      [ date, amount.to_d ]
    end
  end
  private :build_chart_points

  def build_series(account)
    values = dates.map do |date|
      value = account ? Money.new(balance_of(account, date), account.currency) : total_on(date)
      { date: date, value: value }
    end

    Series.from_raw_values(values, interval: weekly? ? "1 week" : "1 day")
  end
  private :build_series

  private
    def money(amount)
      Money.new(amount, currency)
    end

    def folded_month?(month, open_months)
      return false if open_months.nil?

      foldable_month?(month) && !open_months.include?(month)
    end

    def weekly?
      (through - today).to_i > DAILY_POINTS_LIMIT
    end

    # The chart's days and every day with a line.
    def checked_dates
      @checked_dates ||= (dates | active_flows.map(&:date)).sort
    end

    # The chart's days: every day, or one a week for long horizons.
    def dates
      @dates ||= begin
        step = weekly? ? 7 : 1
        list = today.step(through, step).to_a
        list << through unless list.last == through
        list
      end
    end

    # { account_id => balance } at the end of `date`, as in a ledger row.
    def raw_balances_on(date)
      accounts.to_h { |account| [ account.id, balance_of(account, date) ] }
    end

    # Balance of an account at the end of `date`, in its own currency and its
    # own sign (a credit card's balance is what it owes).
    def balance_of(account, date)
      running = running_balances[account.id]
      index = running[:dates].bsearch_index { |day| day > date } || running[:dates].size
      index.zero? ? running[:start] : running[:balances][index - 1]
    end

    # For each account, its balance after each day that has a line, so any
    # date can be answered with a binary search.
    def running_balances
      @running_balances ||= accounts.to_h do |account|
        balance = account.balance.to_d
        deltas = daily_deltas[account.id] || {}
        days = deltas.keys.sort
        balances = days.map { |day| balance += sign_for(account) * deltas[day] }
        [ account.id, { start: account.balance.to_d, dates: days, balances: balances } ]
      end
    end

    # An asset account goes down when money goes out; a card's debt goes up.
    def sign_for(account)
      account.liability? ? 1 : -1
    end

    def net_worth_amount(account, balance)
      amount = to_family_currency(balance, account)
      account.liability? ? -amount : amount
    end

    # { account_id => { date => amount out } } for the lines that count.
    def daily_deltas
      @daily_deltas ||= begin
        deltas = Hash.new { |hash, key| hash[key] = Hash.new(0) }
        active_flows.each { |flow| deltas[flow.account.id][flow.date] += flow.amount if flow.account }
        deltas
      end
    end

    # Recurring movements with no account (a series detected across several
    # accounts) still count in the total, as money going out of "somewhere".
    #
    # Fulas Bank: from running totals by day, with a binary search, rather
    # than adding up every line again for each day asked (the chart and the
    # lowest total ask for over a thousand days).
    def unassigned_until(date)
      days, totals = unassigned_running
      index = days.bsearch_index { |day| day > date } || days.size
      index.zero? ? 0 : -totals[index - 1]
    end

    def unassigned_running
      @unassigned_running ||= begin
        by_day = active_flows.select { |flow| flow.account.nil? }.group_by(&:date).transform_values { |list| list.sum(&:amount) }
        days = by_day.keys.sort
        running = 0
        [ days, days.map { |day| running += by_day[day] } ]
      end
    end

    def to_family_currency(amount, account)
      return amount if account.currency == currency

      Money.new(amount, account.currency).exchange_to(currency).amount
    rescue Money::ConversionError
      amount
    end

    def account_ids
      @account_ids ||= accounts.map(&:id)
    end

    def accounts_by_id
      @accounts_by_id ||= accounts.index_by(&:id)
    end

    # Fulas Bank: the day a payment due on `date` is expected, or nil when it
    # is not: its own day inside the window, or tomorrow when it is overdue
    # but later than the last movement imported for `account_id` (so it has
    # not reached the balance yet). See the class comment.
    def expected_date(date, account_id)
      return date if window.cover?(date)
      return nil if date > through || date < today - OVERDUE_LOOKBACK

      last_imported = last_entry_dates[account_id]
      return nil if last_imported.nil? || date <= last_imported

      window.first
    end

    # { account_id => date of its newest movement up to today }.
    def last_entry_dates
      @last_entry_dates ||= family.entries.where(date: ..today).group(:account_id).maximum(:date)
    end

    def overdue_name(name, due_on, expected_on)
      return name if due_on == expected_on

      I18n.t("forecasts.overdue_line", name: name, date: I18n.l(due_on, format: "%d/%m"))
    end

    # ---- 1. Recurring movements ----

    def recurring_flows
      @recurring_flows ||= worked_out_recurring_flows
    end

    def worked_out_recurring_flows
      series_list = family.recurring_transactions.active.includes(:recurrence_rules).select do |series|
        next false if card_ids.include?(series.destination_account_id) # paying a card off

        series.account_id.nil? || account_ids.include?(series.account_id) ||
          card_ids.include?(series.account_id) || account_ids.include?(series.destination_account_id)
      end

      series_list.flat_map do |series|
        list = flows_for_series(series)
        # The debt plan pays this loan from the month it starts.
        debt_plan&.replaces?(series) ? list.select { |flow| flow.date < debt_plan.starts_on } : list
      end
    end

    # Pending payments already scheduled (with any amount or date the user
    # changed in Bills), then whatever the schedule produces beyond them.
    def flows_for_series(series)
      stored = series.recurring_occurrences.to_a
      covered_until = stored.map(&:original_due_on).max || today

      scheduled = stored.select { |occurrence| occurrence.status == "scheduled" }
                        .filter_map do |occurrence|
                          on = expected_date(occurrence.effective_due_on, series.account_id)
                          [ on, occurrence.remaining_amount, occurrence.original_due_on, occurrence.effective_due_on ] if on
                        end
                        .reject { |_, amount, _| amount.to_d.zero? }

      projected = series.schedule.occurrence_pairs_between(covered_until + 1, through)
                        .select { |pair| pair.original_due_on > covered_until && window.cover?(pair.due_on) }
                        .map { |pair| [ pair.due_on, projected_amount(series), pair.original_due_on, pair.due_on ] }

      (scheduled + projected).flat_map do |date, amount, original_date, due_on|
        series_flows(series, date, amount.to_d.abs, ForecastAdjustment.recurring_key(series, original_date),
                     name: overdue_name(series.display_name, due_on, date))
      end
    end

    def projected_amount(series)
      amount = series.amount_average? && series.expected_amount_avg.present? ? series.expected_amount_avg : series.amount
      amount.to_d.abs
    end

    # A bill takes money out of its account and a salary brings it in; a
    # recurring transfer does both, out of one account and into the other.
    # Both sides share the key, so a change applies to the whole transfer.
    def series_flows(series, date, amount, key, name: series.display_name)
      outflow = series.amount.to_d.positive? || series.destination_account_id.present?
      # A charge on a card is paid from the main account in the end.
      source_account = card_ids.include?(series.account_id) ? main_account : accounts_by_id[series.account_id]
      list = []

      if series.account_id.nil? || source_account
        list << Flow.new(date: date, account: source_account, amount: outflow ? amount : -amount, name: name, source: :recurring, key: key,
                         origin: series.id)
      end

      if (destination = accounts_by_id[series.destination_account_id])
        list << Flow.new(date: date, account: destination, amount: -amount, name: name, source: :recurring, key: key, origin: series.id)
      end

      list
    end

    # ---- 2. One-off movements typed by the user ----

    # Fulas Bank: like a recurring payment, one whose day has passed is still
    # expected (tomorrow) until a movement of that day or later is imported.
    #
    # Fulas Bank: a transfer between two accounts goes out of one and into
    # the other on the same day (both lines open the same movement).
    def planned_flows
      family.forecast_items.where(account_id: account_ids, date: (today - OVERDUE_LOOKBACK)..through).flat_map do |item|
        on = expected_date(item.date, item.account_id)
        next [] unless on

        name = overdue_name(item.name, item.date, on)
        list = [ Flow.new(date: on, account: accounts_by_id[item.account_id], amount: item.signed_amount, name: name, source: :planned, record: item) ]
        if item.transfer? && (destination = accounts_by_id[item.destination_account_id])
          list << Flow.new(date: on, account: destination, amount: -item.amount, name: name, source: :planned, record: item)
        end
        list
      end
    end

    # ---- 3. Everyday variable spending ----

    # One line a month per account, on the month's last day, for the months
    # whose last day is in the window. This month's line is what is left of
    # the estimate after what has already been spent.
    # One line a month, in the main account, with the variable spending of
    # all the accounts and cards together. Fulas Bank: an account left out of
    # the totals ("none" in Editar tabla) is left out here too: a pass-through
    # account, like the one where the payslip deductions come in and go out,
    # has spending whose income is not counted, which would inflate the line.
    def variable_flows
      return [] unless include_variable && main_account

      months.filter_map do |month|
        date = month.end_of_month
        next unless window.cover?(date)

        amount = month == today.beginning_of_month ? month_remaining.total : variable_estimate.combined_monthly(month)
        next unless amount.positive?

        Flow.new(date: date, account: main_account, amount: amount.round(2), name: variable_name(month),
                 source: :variable, key: ForecastAdjustment.variable_key(main_account, month))
      end
    end

    def variable_estimate
      @variable_estimate ||= Forecast::VariableEstimate.new(family, accounts: variable_accounts, today: today, plan: variable_plan,
                                                            budget_source: Forecast::BudgetSource.for_plan(variable_plan, today: today))
    end

    # Fulas Bank: { category id => amount } of the recurring payments still to
    # come this month, as their lines in the table say (changed or left out
    # by the user included). Not income, nor transfers between accounts.
    def pending_recurring_by_category
      month_flows = adjusted(recurring_flows).select do |flow|
        !flow.skipped && flow.amount.positive? && flow.date <= today.end_of_month
      end
      return {} if month_flows.empty?

      categories = family.recurring_transactions
                         .where(id: month_flows.map(&:origin), destination_account_id: nil)
                         .where.not(category_id: nil)
                         .pluck(:id, :category_id).to_h

      month_flows.each_with_object({}) do |flow, totals|
        id = categories[flow.origin]&.to_s
        next unless id

        amount = flow.account ? to_family_currency(flow.amount, flow.account) : flow.amount
        totals[id] = totals.fetch(id, 0.to_d) + amount
      end
    end

    def card_ids
      @card_ids ||= card_accounts.map(&:id)
    end

    def months
      list = []
      month = today.beginning_of_month

      while month <= through
        list << month
        month = month.next_month
      end

      list
    end

    def variable_name(month)
      I18n.t("forecasts.variable_line", month: I18n.l(month, format: "%B %Y"))
    end

    # ---- 4. The debt plan ----

    def debt_plan_flows
      return [] unless debt_plan

      account = accounts_by_id[debt_plan.account_id] || main_account
      return [] unless account

      payments = debt_plan.loan_payments.map do |date, key, loan, amount|
        [ date, I18n.t("forecasts.debt_plan_line", loan: loan), amount, key ]
      end
      contributions = debt_plan.contributions.map do |date, names, amount|
        [ date, I18n.t("forecasts.debt_plan_extra_line", name: names), amount, nil ]
      end

      (payments + contributions).filter_map do |date, name, amount, key|
        next unless window.cover?(date)

        Flow.new(date: date, account: account, amount: amount, name: name, source: :debt_plan, origin: key)
      end
    end

    # ---- 5. Credit card statements and instalments ----

    def card_flows
      card_accounts.flat_map do |card|
        cycle = CreditCard::Cycle.new(card, today: today)
        next [] unless cycle.configured?

        account = accounts_by_id[card.credit_card.payment_account_id] || main_account
        next [] unless account

        statement_flows(card, cycle, account) + financing_flows(card, cycle, account)
      end
    end

    # The purchases already made: the open statement and the last one while
    # it has not been charged. Later purchases are in "Gastos varios".
    def statement_flows(card, cycle, account)
      month = cycle.statement_month_for(today)
      cycle.statements_between(month.prev_month, month).filter_map do |statement|
        next unless statement.amount.positive?

        # Fulas Bank: like any payment, one whose day has passed is still
        # expected (tomorrow) until the account's statement with it is imported.
        on = expected_date(statement.charged_on, account.id)
        next unless on

        name = I18n.t("forecasts.card_statement_line", card: card.name, month: I18n.l(statement.closes_on, format: "%B %Y"))
        Flow.new(date: on, account: account, amount: statement.amount.round(2), source: :card, card: card,
                 name: overdue_name(name, statement.charged_on, on))
      end
    end

    def financing_flows(card, cycle, account)
      card.card_financings.flat_map do |financing|
        financing.charges(cycle).filter_map do |charge|
          next unless window.cover?(charge.date)

          name = case charge.kind
          when :fee
            I18n.t("forecasts.card_fee_line", name: financing.name)
          when :payoff
            I18n.t("forecasts.card_payoff_line", name: financing.name)
          else
            I18n.t("forecasts.card_installment_line", name: financing.name, number: charge.number, count: financing.installments_count)
          end
          Flow.new(date: charge.date, account: account, amount: charge.amount.round(2), name: name, source: :card, card: card)
        end
      end
    end

    # ---- 8. Fulas Bank: bonuses paid partly in shares ----

    # Valued at the security's latest price; a year whose shares cannot be
    # worked out (no price yet) brings only its cash.
    def stock_plan_flows
      family.stock_plans.includes(:grants, :security).flat_map do |plan|
        investment = accounts_by_id[plan.investment_account_id]
        cash = accounts_by_id[plan.cash_account_id] || main_account

        plan.grants.flat_map { |grant| stock_grant_flows(plan, grant, investment, cash) }
      end
    end

    def stock_grant_flows(plan, grant, investment, cash)
      list = []
      value = grant.value(today: today)

      if window.cover?(grant.granted_on)
        if cash && grant.net_cash.positive?
          list << Flow.new(date: grant.granted_on, account: cash, amount: -grant.net_cash, source: :stock_plan, record: grant,
                           name: I18n.t("forecasts.stock_bonus_line", plan: plan.name))
        end
        if investment && value&.positive?
          list << Flow.new(date: grant.granted_on, account: investment, amount: -value, source: :stock_plan, record: grant,
                           name: I18n.t("forecasts.stock_grant_line", plan: plan.name, shares: grant.total_shares(today: today).to_i))
        end
      end

      if window.cover?(grant.sell_on) && value&.positive?
        name = I18n.t("forecasts.stock_sale_line", plan: plan.name, year: grant.granted_on.year, shares: grant.total_shares(today: today).to_i)
        list << Flow.new(date: grant.sell_on, account: investment, amount: value, source: :stock_plan, record: grant, name: name) if investment
        list << Flow.new(date: grant.sell_on, account: cash, amount: -value, source: :stock_plan, record: grant, name: name) if cash
      end

      list
    end

    # ---- 6. Insurance instalments ----

    def insurance_flows
      family.insurances.active.where(payment_frequency: Insurance::CUSTOM_FREQUENCY).includes(:insurance_payments).flat_map do |insurance|
        account = insurance_account(insurance)
        next [] unless account

        # An instalment already paid (charged early) is not expected again.
        paid = insurance.insurance_payments.select(&:paid?).map(&:due_on)

        charges = insurance.installment_charges_between((today - OVERDUE_LOOKBACK)..[ through, insurance.last_charge_day ].compact.min)
        charges.reject { |date, *| paid.include?(date) }.filter_map do |date, amount, number, count|
          on = expected_date(date, insurance.payment_account_id || account.id)
          next unless on

          name = I18n.t("forecasts.insurance_line", name: insurance.name, number: number, count: count)
          Flow.new(date: on, account: account, amount: to_account_currency(amount, account), source: :insurance,
                   key: ForecastAdjustment.insurance_key(insurance, date), name: overdue_name(name, date, on))
        end
      end
    end

    # Fulas Bank: a policy paid every month, quarter, half year or year (see
    # Insurance#periodic_charges_between), unless a recurring movement of
    # about the same amount already pays it.
    def policy_flows
      family.insurances.active.where.not(payment_frequency: Insurance::CUSTOM_FREQUENCY).where.not(premium: nil).flat_map do |insurance|
        account = insurance_account(insurance)
        next [] if account.nil? || paid_by_recurring?(insurance.premium.to_d)

        insurance.periodic_charges_between(window).map do |date, amount|
          Flow.new(date: date, account: account, amount: to_account_currency(amount, account), source: :insurance,
                   key: ForecastAdjustment.insurance_key(insurance, date), name: insurance.name)
        end
      end
    end

    # ---- 7. Loans ----

    # Fulas Bank: each loan's instalment, every month on its payment day, in
    # the main account, until the loan is paid off. Not when the debt plan
    # feeds the forecast (it has its own payments), nor when a recurring
    # movement already pays it.
    def loan_flows
      return [] if debt_plan || main_account.nil?

      family.accounts.visible.where(accountable_type: "Loan").includes(:accountable).flat_map do |loan_account|
        loan = loan_account.accountable
        payment = loan.monthly_payment&.amount || loan.payment_amount
        next [] if payment.blank? || !payment.to_d.positive? || loan.paid_off?(as_of: today)
        next [] if paid_by_recurring?(payment.to_d, destination: loan_account)

        loan_payment_days(loan).map do |date|
          Flow.new(date: date, account: main_account, amount: to_account_currency(Money.new(payment, loan_account.currency), main_account),
                   source: :loan, key: ForecastAdjustment.loan_key(loan_account, date), origin: loan_account.id,
                   name: I18n.t("forecasts.loan_line", name: loan_account.name))
        end
      end
    end

    # The loan's payment days in the window: its day of the month (or its
    # start's), up to its last instalment when the term is known.
    def loan_payment_days(loan)
      day = loan.payment_day || loan.start_date&.day || 1
      remaining = loan.remaining_months(as_of: today)
      last = remaining ? today.advance(months: remaining) : through

      months.filter_map do |month|
        date = month.change(day: [ day, month.end_of_month.day ].min)
        date if window.cover?(date) && date <= last
      end
    end

    # A recurring movement in force that already pays this: towards the
    # loan's account, or of about the same amount.
    def paid_by_recurring?(amount, destination: nil)
      recurring_in_force.any? do |series|
        (destination && (series.destination_account_id == destination.id || series.loan_account_id == destination.id)) ||
          (series.amount.to_d.abs - amount).abs <= amount * SAME_AMOUNT_TOLERANCE
      end
    end

    def recurring_in_force
      @recurring_in_force ||= family.recurring_transactions.where(status: "active").to_a
    end

    # The account it is charged to, if the forecast shows it; a card's
    # charges are paid from the main account in the end, as is a policy with
    # no account set.
    def insurance_account(insurance)
      accounts_by_id[insurance.payment_account_id] || main_account
    end

    def to_account_currency(money, account)
      return money.amount if money.currency.iso_code == account.currency

      money.exchange_to(account.currency).amount
    rescue Money::ConversionError
      money.amount
    end

    # ---- The user's changes to the lines above ----

    def adjustments
      @adjustments ||= ForecastAdjustment.where(family_id: family.id).index_by(&:key)
    end

    # Another date (still inside the window, or the line goes), amount (in
    # the same direction) or name, or left out.
    def adjusted(list)
      return list if adjustments.empty?

      list.filter_map do |flow|
        adjustment = adjustments[flow.key]
        next flow unless adjustment

        date = adjustment.date || flow.date
        next unless window.cover?(date)

        amount = flow.amount
        amount = flow.inflow? ? -adjustment.amount.to_d : adjustment.amount.to_d if adjustment.amount

        flow.with(date: date, amount: amount, name: adjustment.name.presence || flow.name,
                  skipped: adjustment.skipped, adjusted: true)
      end
    end
end
