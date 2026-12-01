require "test_helper"

class InvestmentsOverview::AnnualReturnTest < ActiveSupport::TestCase
  include EntriesTestHelper

  setup do
    @family = families(:empty)
    @today = Date.new(2026, 10, 15)
  end

  test "a contribution that doubled in a year is 100 % a year" do
    fund = investment("Fondo", balance: 2_000)
    contribute(fund, 1_000, @today - 365)

    assert_in_delta 1.0, annual_return([ fund ]).rate_for(fund), 0.001
  end

  test "money put in recently weighs less than money put in long ago" do
    fund = investment("Fondo", balance: 2_100)
    contribute(fund, 1_000, @today - 365)
    contribute(fund, 1_000, @today - 30)

    rate = annual_return([ fund ]).rate_for(fund)

    # A simple return would be 5 %; the old euro carried most of the gain.
    assert_operator rate, :>, 0.05
    assert_operator rate, :<, 0.11
  end

  test "adds the accounts together, and leaves out those with nothing to measure" do
    fund = investment("Fondo", balance: 1_100)
    contribute(fund, 1_000, @today - 365)
    shares = investment("Acciones", balance: 2_400)
    contribute(shares, 2_000, @today - 365)
    by_hand = investment("Fondo a mano", balance: 5_000)

    result = annual_return([ fund, shares, by_hand ])

    assert_equal [ fund, shares ], result.measured
    # 3_000 put in a year ago are worth 3_500 today.
    assert_in_delta 500.0 / 3_000, result.rate, 0.001
  end

  test "less than a year of history is not annualised" do
    shares = investment("Acciones BBVA", balance: 1_920)
    contribute(shares, 400, @today - 6)

    result = annual_return([ shares ])

    assert_nil result.rate_for(shares), "380 % in six days would annualise to a number with dozens of digits"
    assert_nil result.rate
    assert result.young?(shares)
    assert result.young?
  end

  test "an account without brokerage cash measures its buys and sales, not stray money movements" do
    shares = investment("Acciones", balance: 1_500)
    shares.accountable.update_column(:brokerage_cash, false)
    security = Security.create!(ticker: "BBVA.MC", offline: true)
    create_trade(security, account: shares, qty: 100, price: 10, date: @today - 365, currency: "EUR")
    # A deposit left over from when the account had cash: not money put in.
    contribute(shares, 5_000, @today - 365)

    assert_in_delta 0.5, annual_return([ shares.reload ]).rate_for(shares), 0.001
  end

  test "an account without brokerage cash and no trades measures its transfers" do
    plan = investment("Plan de pensiones", balance: 1_500)
    plan.accountable.update_column(:brokerage_cash, false)
    contribute(plan, 1_000, @today - 365)

    plan.reload
    assert_in_delta 0.5, annual_return([ plan ]).rate_for(plan), 0.001

    overview = InvestmentsOverview.new(@family, user: users(:empty))
    row = overview.rows.find { |each| each.account == plan }
    assert_equal Money.new(1_000, "EUR"), row.contributed
    assert_equal Money.new(500, "EUR"), row.gain
  end

  private
    def annual_return(accounts)
      InvestmentsOverview::AnnualReturn.new(accounts, currency: "EUR", today: @today)
    end

    def investment(name, balance:)
      @family.accounts.create!(name: name, balance: balance, currency: "EUR", accountable: Investment.new)
    end

    def contribute(account, amount, date)
      create_transaction(account: account, name: "Aportación", amount: -amount, date: date, currency: "EUR")
    end
end
