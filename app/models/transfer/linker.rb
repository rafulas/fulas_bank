# Turns a movement into one side of a transfer. The other side is either a
# movement already there (`matched_entry`) or, with only `target_account`, a
# new one created in that account. Used by the matcher and, in Fulas Bank, by
# the account picker offered when a movement goes to «Traspasos».
class Transfer::Linker
  # Fulas Bank: marks a movement created as the other side of a transfer, so
  # the bank's own line for it, imported later, is not added again (see
  # TransactionImport).
  COUNTERPART_KEY = "transfer_counterpart".freeze

  def initialize(entry:, matched_entry: nil, target_account: nil, counterpart_name: nil)
    @entry = entry
    @matched_entry = matched_entry
    @target_account = target_account
    @counterpart_name = counterpart_name
  end

  def link!
    transfer = build_transfer

    Transfer.transaction do
      transfer.save!

      # Use DESTINATION (inflow) account for kind, matching Transfer::Creator logic
      destination_account = transfer.inflow_transaction.entry.account
      outflow_attrs = { kind: Transfer.kind_for_account(destination_account) }

      if outflow_attrs[:kind] == "investment_contribution"
        category = destination_account.family.investment_contributions_category
        outflow_attrs[:category] = category if category.present? && transfer.outflow_transaction.category_id.blank?
      end

      transfer.outflow_transaction.update!(outflow_attrs)
      transfer.inflow_transaction.update!(kind: "funds_movement")
    end

    transfer.sync_account_later
    transfer
  end

  private
    attr_reader :entry, :matched_entry, :target_account, :counterpart_name

    def build_transfer
      other = matched_entry ? matched_entry.transaction : counterpart

      transfer = Transfer.find_or_initialize_by(
        inflow_transaction: entry.amount.negative? ? entry.transaction : other,
        outflow_transaction: entry.amount.negative? ? other : entry.transaction
      )
      transfer.status = "confirmed"
      transfer
    end

    def counterpart
      Transaction.new(
        extra: { COUNTERPART_KEY => true },
        entry: target_account.entries.build(
          amount: entry.amount * -1,
          currency: entry.currency,
          date: entry.date,
          name: counterpart_name || "Transfer to #{entry.amount.negative? ? entry.account.name : target_account.name}",
          user_modified: true
        )
      )
    end
end
