# Fulas Bank: right after a movement goes to «Traspasos», the dialog to pick
# the other account opens (it can be closed, to only categorize).
module OffersTransferAccount
  extend ActiveSupport::Concern

  private
    def transfer_account_stream(entry, category_before:)
      transaction = entry.transaction
      return if transaction.category_id == category_before
      return unless Transfer::AccountChoice.pending?(entry)
      return unless entry.account.permission_for(Current.user).in?(%i[owner full_control])

      accounts = Account.in_picker_order(Current.family.accounts.writable_by(Current.user).visible.alphabetically.to_a)

      turbo_stream.update("modal",
        partial: "transactions/transfer_accounts/dialog",
        locals: { entry: entry, options: Transfer::AccountChoice.new(entry, accounts: accounts).options })
    end
end
