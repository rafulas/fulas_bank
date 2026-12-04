# Fulas Bank: the accounts a movement in «Traspasos» can go to (money out) or
# come from (money in), each with the movement already there that would be
# its other side: same amount the other way, a few days apart.
class Transfer::AccountChoice
  # The same window the app pairs transfers with on its own: a wider one
  # would take last month's identical transfer.
  DAYS = 4

  # Things owned, not accounts money is moved to.
  LEFT_OUT = %w[Vehicle Property OtherAsset].freeze

  Option = Data.define(:account, :match)

  # Whether a movement is waiting for its other account.
  def self.pending?(entry)
    transaction = entry.entryable
    transaction.is_a?(Transaction) && !!transaction.category&.special_transfers? &&
      !transaction.transfer? && transaction.transfer.blank? &&
      !entry.split_parent? && !entry.split_child?
  end

  def initialize(entry, accounts:)
    @entry = entry
    @accounts = accounts
  end

  def options
    usable = @accounts.reject { |account| account.id == @entry.account_id || LEFT_OUT.include?(account.accountable_type) }
    # Those with the movement already there go first.
    usable.map { |account| Option.new(account: account, match: matches[account.id]) }
          .partition(&:match).flatten
  end

  def match_in(account)
    matches[account.id]
  end

  private
    def matches
      @matches ||= begin
        side = @entry.amount.negative? ? :outflow_transaction : :inflow_transaction
        ids = @entry.transaction.transfer_match_candidates(date_window: DAYS).map { |transfer| transfer.public_send("#{side}_id") }

        Entry.where(entryable_type: "Transaction", entryable_id: ids, currency: @entry.currency, amount: -@entry.amount)
             .to_a
             .reject { |other| other.split_parent? || other.split_child? }
             .group_by(&:account_id)
             .transform_values { |others| others.min_by { |other| (other.date - @entry.date).abs } }
      end
    end
end
