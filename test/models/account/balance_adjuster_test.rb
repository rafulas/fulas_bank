require "test_helper"

class Account::BalanceAdjusterTest < ActiveSupport::TestCase
  include EntriesTestHelper

  setup do
    @family = families(:empty)
    @account = @family.accounts.create!(name: "BBVA", balance: 950, cash_balance: 950, currency: "USD", accountable: Depository.new)
    @account.entries.create!(
      date: 30.days.ago.to_date, name: "Saldo inicial", amount: 1000, currency: "USD",
      entryable: Valuation.new(kind: "opening_anchor")
    )
    create_transaction(account: @account, name: "Compra", amount: 50, date: 5.days.ago.to_date)
  end

  test "the balance is the running total of the movements" do
    assert_equal 950, adjuster.balance_on(Date.current)
    assert_equal 1000, adjuster.balance_on(10.days.ago.to_date)
  end

  test "typing the bank's balance moves the starting balance and writes no movement" do
    assert_no_difference "@account.entries.count" do
      result = adjuster.adjust_to(balance: 1000)

      assert result.success?
      assert_equal 50, result.adjustment_amount
    end

    assert_equal 1000, adjuster.balance_on(Date.current)
    assert_equal 1050, adjuster.balance_on(10.days.ago.to_date), "before the expense, worked back from today"

    create_transaction(account: @account, name: "Traspaso", amount: 99.99, date: Date.current)

    assert_in_delta 900.01, adjuster.balance_on(Date.current), 0.001
  end

  test "the same balance changes nothing" do
    result = adjuster.adjust_to(balance: 950)

    assert result.success?
    assert_equal 0, result.adjustment_amount
    assert_equal 1000, opening(@account)
  end

  test "a dry run says the difference and changes nothing" do
    result = adjuster.adjust_to(balance: 900, dry_run: true)

    assert_equal(-50, result.adjustment_amount)
    assert_equal 950, result.old_balance
    assert_equal 900, result.new_balance
    assert_equal 1000, opening(@account)
  end

  test "on a past day that day ends with the balance and the rest moves with it" do
    adjuster.adjust_to(balance: 1100, date: 10.days.ago.to_date)

    assert_equal 1100, adjuster.balance_on(10.days.ago.to_date)
    assert_equal 1050, adjuster.balance_on(Date.current)
  end

  test "a day before the account's first one moves by what it started with" do
    adjuster.adjust_to(balance: 1200, date: 60.days.ago.to_date)

    assert_equal 1200, opening(@account)
    assert_equal 1150, adjuster.balance_on(Date.current)
  end

  test "an account without an opening balance gets one" do
    account = @family.accounts.create!(name: "Nueva", balance: 0, currency: "USD", accountable: Depository.new)
    create_transaction(account: account, name: "Compra", amount: 20, date: 3.days.ago.to_date)

    Account::BalanceAdjuster.new(account).adjust_to(balance: 100)

    assert_equal 120, opening(account)
    assert_equal 100, Account::BalanceAdjuster.new(account.reload).balance_on(Date.current)
  end

  test "movements before the entered balance are still worked out backwards" do
    create_transaction(account: @account, name: "Antigua", amount: 10, date: 40.days.ago.to_date)

    adjuster.adjust_to(balance: 1000)

    assert_equal 1000, adjuster.balance_on(Date.current)
    assert_equal 1050, adjuster.balance_on(30.days.ago.to_date)
  end

  test "a card is a debt and moves the same way" do
    card = @family.accounts.create!(name: "Tarjeta", balance: 300, cash_balance: 300, currency: "USD", accountable: CreditCard.new)
    card.entries.create!(
      date: 30.days.ago.to_date, name: "Saldo inicial", amount: 300, currency: "USD",
      entryable: Valuation.new(kind: "opening_anchor")
    )
    create_transaction(account: card, name: "Compra", amount: 20, date: 2.days.ago.to_date)

    assert_no_difference "card.entries.count" do
      Account::BalanceAdjuster.new(card).adjust_to(balance: 310)
    end

    assert_equal 290, opening(card)
    assert_equal 310, Account::BalanceAdjuster.new(card.reload).balance_on(Date.current)
  end

  test "«Nuevo saldo» on a current account adds nothing; on a value-tracked account, a dated value" do
    assert_no_difference "@account.entries.count" do
      assert @account.create_reconciliation(balance: 1200, date: Date.current).success?
    end

    house = @family.accounts.create!(name: "Casa", balance: 200_000, currency: "USD", accountable: Property.new)
    assert_difference -> { house.entries.where(entryable_type: "Valuation").count } => 1 do
      assert house.create_reconciliation(balance: 210_000, date: Date.current).success?
    end
  end

  test "only for manual current accounts and cards" do
    assert Account::BalanceAdjuster.applies_to?(@account)
    assert_not Account::BalanceAdjuster.applies_to?(accounts(:other_asset))
    assert_not Account::BalanceAdjuster.applies_to?(accounts(:loan))
  end

  private
    def opening(account)
      account.valuations.opening_anchor.sole.entry.reload.amount
    end

    def adjuster
      Account::BalanceAdjuster.new(@account.reload)
    end
end
