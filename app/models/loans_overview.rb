# Fulas Bank: the "Préstamos" screen, a first version. Every loan the user
# can see, with what is still owed, what was borrowed, how much has been
# repaid, its rate, its instalment and when it ends; and the totals of all of
# them. It only reads what the loan accounts already know (see Loan).
class LoansOverview
  Row = Data.define(:account, :loan, :pending, :borrowed, :paid_ratio, :monthly_payment, :payoff_date, :remaining_months) do
    def rate
      loan.interest_rate
    end

    def property
      loan.asset_account
    end

    def payroll_deducted?
      loan.payroll_deducted?
    end
  end

  # Fulas Bank: one instalment of a loan, the last one due or the next one.
  # `status` is :paid (a bank movement is linked to it), :payroll (taken out
  # of the pay), :unlinked (due, with no movement linked yet) or :expected.
  Installment = Data.define(:row, :payment, :status)

  attr_reader :family, :user, :today

  def initialize(family, user:, today: Date.current)
    @family = family
    @user = user
    @today = today
  end

  def currency
    family.currency
  end

  # Fulas Bank: the loans still being paid. Those paid off (see
  # Loan#paid_off?) are kept apart in #paid_off_rows and left out of the
  # totals, as deactivated recurring payments are.
  def rows
    @rows ||= all_rows.reject { |row| row.loan.paid_off?(as_of: today) }
  end

  def paid_off_rows
    @paid_off_rows ||= all_rows.select { |row| row.loan.paid_off?(as_of: today) }
  end

  def empty?
    all_rows.empty?
  end

  def all_rows
    @all_rows ||= loan_accounts.map do |account|
      loan = account.accountable
      projection = loan.payoff_projection(as_of: today) if loan.amortizable?

      Row.new(
        account: account,
        loan: loan,
        pending: Money.new(account.balance.to_d.abs, account.currency),
        borrowed: (loan.original_balance if loan.original_balance.amount.positive?),
        paid_ratio: loan.balance_paid_ratio,
        monthly_payment: loan.monthly_payment || (Money.new(loan.payment_amount, account.currency) if loan.payment_amount),
        payoff_date: (projection.payoff_date if projection&.applicable?),
        remaining_months: loan.remaining_months(as_of: today)
      )
    end.sort_by { |row| -row.pending.amount }
  end

  # Fulas Bank: for each loan still being paid, the last instalment due and
  # the next one, most recent first within the loan, loans by date. Loans
  # without a schedule have none.
  def installments
    @installments ||= rows.flat_map do |row|
      schedule = row.loan.amortization_schedule
      next [] if schedule.nil?

      past = schedule.payments.select { |payment| payment.date <= today }.last
      upcoming = schedule.payments.find { |payment| payment.date > today }
      [ past, upcoming ].compact.map { |payment| Installment.new(row: row, payment: payment, status: installment_status(row, payment)) }
    end.sort_by { |installment| installment.payment.date }
  end

  # Fulas Bank: what the family's debt plan says (as on its page), for the
  # Préstamos card: when there are no debts left, the interest it saves
  # against paying only the instalments, and the first loan it clears.
  PlanSummary = Data.define(:payoff_date, :saved_interest, :months_saved, :first_paid_off)

  def debt_plan_summary
    return @debt_plan_summary if defined?(@debt_plan_summary)

    plan = family.debt_plan || family.build_debt_plan
    schedule = plan.schedule(user, today: today)
    @debt_plan_summary = if schedule.loans.any?
      baseline = plan.schedule(user, today: today, strategy: "no_snowball", with_extras: false)
      PlanSummary.new(payoff_date: schedule.payoff_date,
                      saved_interest: [ baseline.total_interest - schedule.total_interest, 0 ].max,
                      months_saved: [ baseline.months.size - schedule.months.size, 0 ].max,
                      first_paid_off: schedule.first_paid_off)
    end
  end

  # The next instalment of any loan.
  def next_installment
    installments.find { |installment| installment.payment.date > today }
  end

  # The strategy of the family's debt plan, the first one when there is none.
  def debt_plan_strategy
    family.debt_plan&.strategy || DebtPlan::Schedule::STRATEGIES.first
  end

  def total_pending
    sum(rows.map(&:pending))
  end

  def total_borrowed
    sum(rows.filter_map(&:borrowed))
  end

  def total_monthly_payment
    sum(rows.filter_map(&:monthly_payment))
  end

  # Share of everything borrowed that has been repaid.
  def total_paid_ratio
    borrowed = total_borrowed.amount
    return nil unless borrowed.positive?

    (1 - total_pending.amount / borrowed).clamp(0, 1).to_f
  end

  private
    def installment_status(row, payment)
      return :expected if payment.date > today

      linked = row.loan.payment_links.includes(:entry).any? { |link| link.scheduled_payment&.number == payment.number }
      return :paid if linked

      row.payroll_deducted? ? :payroll : :unlinked
    end

    def loan_accounts
      family.accounts.accessible_by(user).visible.where(accountable_type: "Loan").includes(:accountable).alphabetically.to_a
    end

    def sum(amounts)
      Money.new(amounts.sum { |money| to_family_currency(money) }, currency)
    end

    def to_family_currency(money)
      return money.amount if money.currency.iso_code == currency

      money.exchange_to(currency).amount
    rescue Money::ConversionError
      money.amount
    end
end
