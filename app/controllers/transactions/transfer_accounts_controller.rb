# Fulas Bank: the other account of a movement in «Traspasos», picked with one
# tap instead of going through the matcher. A movement already there is
# paired with it; otherwise it is created.
class Transactions::TransferAccountsController < ApplicationController
  include AccountAuthorizable

  before_action :set_entry

  def new
    @options = choice.options
  end

  def create
    account = writable_accounts.find { |candidate| candidate.id == params[:account_id] }
    raise ActiveRecord::RecordNotFound unless account

    return unless require_account_permission!(@entry.account, redirect_path: transactions_path)

    match = choice.match_in(account)
    Transfer::Linker.new(entry: @entry, matched_entry: match, target_account: account, counterpart_name: @entry.name).link!

    flash.now[:notice] = t(match ? ".paired" : ".created", account: account.name)

    respond_to do |format|
      format.turbo_stream do
        rows = [ @entry, match ].compact.map { |row| turbo_stream.replace(helpers.dom_id(row), partial: "entries/entry", locals: { entry: row.reload }) }
        render turbo_stream: [
          turbo_stream.update("modal", ""),
          turbo_stream.update("drawer", ""),
          *rows,
          *flash_notification_stream_items
        ]
      end
      format.any { redirect_back_or_to transactions_path, notice: flash.now[:notice] }
    end
  end

  private
    def set_entry
      @entry = Current.accessible_entries.where(entryable_type: "Transaction").find(params[:transaction_id])
      redirect_to transactions_path unless Transfer::AccountChoice.pending?(@entry)
    end

    def choice
      Transfer::AccountChoice.new(@entry, accounts: writable_accounts)
    end

    def writable_accounts
      @writable_accounts ||= Account.in_picker_order(Current.family.accounts.writable_by(Current.user).visible.alphabetically.to_a)
    end
end
