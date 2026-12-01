require "test_helper"

class Account::AdjustmentsToStartingBalanceTest < ActiveSupport::TestCase
  include EntriesTestHelper

  setup do
    @family = families(:empty)
    @account = @family.accounts.create!(name: "BBVA", balance: 760, cash_balance: 760, currency: "USD", accountable: Depository.new)
    @account.entries.create!(
      date: 20.days.ago.to_date, name: "Saldo inicial", amount: 1000, currency: "USD",
      entryable: Valuation.new(kind: "opening_anchor")
    )
    create_transaction(account: @account, name: "Compra", amount: 100, date: 15.days.ago.to_date)
    adjust(100, 10.days.ago.to_date) # balance -100
    adjust(40, Date.current)         # balance -40
  end

  test "adjustments go and today's balance stays, worked back through real movements" do
    assert_equal 760, balance_on(Date.current)

    result = run_conversion

    assert_equal [ @account ], result.converted
    assert_empty Account::BalanceAdjuster.adjustments_for(@account)
    assert_equal 760, balance_on(Date.current)
    assert_equal 760, balance_on(12.days.ago.to_date)
    assert_equal 860, balance_on(18.days.ago.to_date)
  end

  test "an adjustment edited by hand is kept as an ordinary movement" do
    edited = Account::BalanceAdjuster.adjustments_for(@account).find_by!(date: Date.current)
    edited.update!(name: "Apple", excluded: false)

    run_conversion

    assert Entry.exists?(edited.id)
    assert_empty Account::BalanceAdjuster.adjustments_for(@account)
    assert_equal 760, balance_on(Date.current)
  end

  test "running it again changes nothing" do
    run_conversion

    assert_no_difference "Entry.count" do
      assert_empty run_conversion.converted
    end
  end

  private
    def adjust(amount, date)
      Account::BalanceAdjuster.new(@account).write_adjustment(-amount, date)
    end

    def run_conversion
      Account::AdjustmentsToStartingBalance.run(Account.where(id: @account.id))
    end

    def balance_on(date)
      Account::BalanceAdjuster.new(@account.reload).balance_on(date)
    end
end
