require "test_helper"

class Transactions::TransferAccountsControllerTest < ActionDispatch::IntegrationTest
  include EntriesTestHelper
  include ActionView::RecordIdentifier

  setup do
    sign_in @user = users(:family_admin)
    @from = accounts(:depository)
    @to = accounts(:credit_card)
    @category = @user.family.categories.find_by(special: "transfers") ||
                @user.family.categories.create!(name: "Traspasos", special: "transfers")
    @charge = create_transaction(account: @from, name: "Adeudo tarjeta", amount: 256.16, category: @category)
  end

  test "choosing Traspasos opens the account picker" do
    charge = create_transaction(account: @from, name: "Adeudo", amount: 10)

    patch transaction_category_url(charge, format: :turbo_stream), params: {
      entry: { entryable_type: "Transaction", entryable_attributes: { id: charge.entryable_id, category_id: @category.id } }
    }

    assert_response :success
    assert_includes response.body, new_transaction_transfer_account_path(charge).sub("/new", "")
  end

  test "lists the other accounts" do
    get new_transaction_transfer_account_url(@charge)

    assert_response :success
    assert_select "[data-testid=transfer-account-options]", text: /#{@to.name}/
  end

  test "creates the other side when the account has none" do
    assert_difference -> { @to.entries.count } => 1, -> { Transfer.count } => 1 do
      post transaction_transfer_account_url(@charge, account_id: @to.id, format: :turbo_stream)
    end

    other = @charge.reload.transaction.transfer.inflow_transaction
    assert_equal BigDecimal("-256.16"), other.entry.amount
    assert_equal "Adeudo tarjeta", other.entry.name
    assert other.extra[Transfer::Linker::COUNTERPART_KEY]
    assert_equal "cc_payment", @charge.transaction.reload.kind
  end

  test "pairs the movement already there" do
    existing = create_transaction(account: @to, name: "Pago recibido", amount: -256.16, date: 2.days.ago.to_date)

    assert_no_difference -> { Entry.count } do
      post transaction_transfer_account_url(@charge, account_id: @to.id, format: :turbo_stream)
    end

    assert_equal existing.transaction, @charge.reload.transaction.transfer.inflow_transaction
  end

  test "importing the bank's line later does not add it twice" do
    post transaction_transfer_account_url(@charge, account_id: @to.id, format: :turbo_stream)

    import = @user.family.imports.create!(type: "TransactionImport", account: @to, date_format: "%Y-%m-%d",
                                          date_col_label: "date", amount_col_label: "amount", name_col_label: "name",
                                          signage_convention: "inflows_positive",
                                          raw_file_str: "date,amount,name\n#{1.day.ago.to_date.iso8601},256.16,SU PAGO\n")
    import.generate_rows_from_csv
    import.reload

    assert_no_difference -> { @to.entries.count } do
      import.import!
    end
    assert_equal "SU PAGO", @charge.reload.transaction.transfer.inflow_transaction.entry.name
  end
end
