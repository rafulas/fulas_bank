# Fulas Bank: «Actualizar saldo» on a current account or a card. The balance
# is a running total: every movement created, edited or deleted moves it.
# Typing the balance the bank shows writes no movement and fixes no day: it
# moves the account's starting balance by the difference, so the typed day
# ends with that balance, earlier days are worked out back from it through
# the movements, and later movements keep adding up on top.
#
#   today the app says 1.320 €, the bank says 1.300 €, spent 20 € yesterday
#     -> today 1.300 €, before that expense 1.320 € (not 1.340 €)
#
# The whole history moves by the difference. If it came from a movement that
# is missing or wrong, the days before that movement stay off by that much.
#
# Only for manual cash accounts (Depository, CreditCard), whose balance is the
# sum of their movements. Accounts tracked by their value (savings policies,
# funds, loans, a house) keep the dated values of Account::ReconciliationManager.
#
# Until December 2026 the difference was written as an «Ajuste de saldo»
# movement (marked with `extra["balance_adjustment"]`), which card statements
# counted as spending. Account::AdjustmentsToStartingBalance removes them;
# .write_adjustment stays for the older migration (Account::PinsToAdjustments).
class Account::BalanceAdjuster
  MARKER = "balance_adjustment".freeze

  # The same shape as Account::ReconciliationManager's result, so the
  # «Actualizar saldo» confirmation and the import balance check read either.
  Result = Struct.new(
    :success?, :old_cash_balance, :old_balance, :new_cash_balance, :new_balance, :error_message, :adjustment_amount,
    keyword_init: true
  )

  attr_reader :account

  def self.applies_to?(account)
    account.present? && !account.linked? && account.balance_type == :cash
  end

  def self.adjustments_for(account)
    account.entries.joins("INNER JOIN transactions ON transactions.id = entries.entryable_id AND entries.entryable_type = 'Transaction'")
           .where("transactions.extra @> ?", { MARKER => true }.to_json)
  end

  def initialize(account)
    @account = account
  end

  # Leaves the account at `balance` at the end of `date` by moving its
  # starting balance. `adjustment_amount` in the result is the difference as
  # the balance sees it (negative lowers it).
  def adjust_to(balance:, date: Date.current, dry_run: false)
    balance = balance.to_d
    date = date.to_date
    old_balance = nil
    difference = nil

    Account.transaction do
      Account.where(id: account.id).lock.pick(:id) unless dry_run
      account.reset_balance_managers
      old_balance = balance_on(date)
      difference = balance - old_balance
      shift_history(difference) unless dry_run || difference.zero?
    end

    Result.new(
      success?: true,
      old_cash_balance: old_balance, old_balance: old_balance,
      new_cash_balance: balance, new_balance: balance,
      error_message: nil, adjustment_amount: difference
    )
  rescue => e
    Result.new(success?: false, error_message: e.message)
  end

  # The balance at the end of `date` as the account's movements make it
  # (worked out afresh, not the cached balance a background sync may not
  # have caught up with yet). Before the account's first day, what it
  # started that day with.
  def balance_on(date)
    rows = Balance::ForwardCalculator.new(account).calculate
    day = rows.select { |row| row.date <= date }.max_by(&:date)
    return day.balance.to_d if day

    rows.min_by(&:date)&.start_cash_balance.to_d
  end

  # Moves every day's balance by `difference`: the opening balance and any
  # other dated balance the account has. An account without an opening
  # balance gets one on its first day.
  def shift_history(difference)
    manager = Account::OpeningBalanceManager.new(account)
    opening_date = manager.opening_date unless manager.has_opening_anchor?
    valuations = account.entries.where(entryable_type: "Valuation").to_a

    valuations.each { |entry| entry.update!(amount: entry.amount + difference) }

    if opening_date && valuations.none? { |entry| entry.date == opening_date }
      account.entries.create!(
        date: opening_date,
        name: Valuation.build_opening_anchor_name(account.accountable_type),
        amount: difference,
        currency: account.currency,
        entryable: Valuation.new(kind: "opening_anchor")
      )
    end

    account.reset_balance_managers
  end

  # Writes `difference` (in balance terms) as the adjustment movement of
  # `date`. Only for Account::PinsToAdjustments (see above).
  def write_adjustment(difference, date)
    # An entry's amount is money out: for an asset a positive amount lowers
    # the balance; for a card (a debt) it raises it.
    amount = account.asset? ? -difference : difference
    existing = self.class.adjustments_for(account).where(date: date).order(:created_at).first

    if existing
      total = existing.amount + amount
      total.zero? ? existing.destroy! : existing.update!(amount: total)
    else
      account.entries.create!(
        date: date,
        name: self.class.entry_name(account.family),
        amount: amount,
        currency: account.currency,
        excluded: true,
        entryable: Transaction.new(category: excluded_category, extra: { MARKER => true })
      )
    end
  end

  def self.entry_name(family)
    I18n.t("account.balance_adjuster.name", locale: family&.locale.presence || I18n.default_locale, default: "Ajuste de saldo")
  end

  private
    def excluded_category
      account.family.categories.find_by(special: "excluded")
    end
end
