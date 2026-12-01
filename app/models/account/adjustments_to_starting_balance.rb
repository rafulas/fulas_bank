# Fulas Bank: removes the «Ajuste de saldo» movements and folds them into each
# account's starting balance (see Account::BalanceAdjuster), so the balance
# the account has today stays the same and earlier days are worked out back
# from it through real movements only.
#
# An adjustment that was renamed or taken out of «excluded» by hand is no
# longer one: it is kept as an ordinary movement, without the mark.
#
# Each account is checked before it is kept: if today's balance would differ
# by a cent, nothing is changed in it (reported in #skipped).
class Account::AdjustmentsToStartingBalance
  TOLERANCE = BigDecimal("0.005")

  attr_reader :converted, :skipped

  def self.run(scope = Account.all)
    new.tap { |runner| runner.run(scope) }
  end

  def initialize
    @converted = []
    @skipped = []
  end

  def run(scope)
    scope.where(accountable_type: %w[Depository CreditCard]).find_each do |account|
      next unless Account::BalanceAdjuster.applies_to?(account)

      marked = Account::BalanceAdjuster.adjustments_for(account).includes(:entryable).to_a
      adjustments, edited = marked.partition { |entry| untouched?(entry) }
      edited.each { |entry| unmark(entry) }
      convert(account, adjustments) if adjustments.any?
    end
    self
  end

  private
    def untouched?(entry)
      entry.excluded? && adjustment_names.include?(entry.name)
    end

    def adjustment_names
      @adjustment_names ||= I18n.available_locales.filter_map do |locale|
        I18n.t("account.balance_adjuster.name", locale: locale, default: "").presence
      end | [ "Ajuste de saldo" ]
    end

    # An edited one stays, shown in the lists like any other movement.
    def unmark(entry)
      transaction = entry.entryable
      transaction.update!(extra: transaction.extra.except(Account::BalanceAdjuster::MARKER))
    end

    def convert(account, adjustments)
      adjuster = Account::BalanceAdjuster.new(account)
      date = [ account.entries.maximum(:date), Date.current ].compact.max
      before = adjuster.balance_on(date)
      done = false

      # A savepoint of its own: a migration already runs inside a transaction.
      Account.transaction(requires_new: true) do
        adjustments.each(&:destroy!)
        account.reset_balance_managers

        difference = before - adjuster.balance_on(date)
        adjuster.shift_history(difference) unless difference.zero?

        raise ActiveRecord::Rollback if (adjuster.balance_on(date) - before).abs > TOLERANCE

        done = true
      end

      (done ? converted : skipped) << account
    ensure
      account.reload
    end
end
