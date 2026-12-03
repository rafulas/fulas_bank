require "test_helper"

# The Overview tab captures one reference date and every date-sensitive figure
# on it -- the repayment card's current instalment included -- answers for it.
class LoanOverviewViewTest < ActionView::TestCase
  helper AccountsHelper, LoansHelper

  setup do
    @account = Account.create!(
      family: families(:dylan_family),
      name: "Overview Loan",
      balance: 12_000,
      currency: "USD",
      accountable: Loan.create!(
        subtype: "auto", interest_rate: 0, term_months: 12,
        rate_type: "fixed", start_date: Date.new(2026, 1, 15)
      )
    )
  end

  # Fulas Bank: the instalment moved to the loan's card above the chart,
  # which takes the page's date like the tab did.
  test "the next instalment is the one for the page's date, not the clock's" do
    as_of = Date.new(2026, 4, 20)
    expected = @account.loan.payment_breakdown(as_of: as_of)[:date]
    clock = @account.loan.payment_breakdown(as_of: Date.new(2026, 9, 28))[:date]
    assert_not_equal expected, clock, "precondition: the two dates must differ"

    travel_to Date.new(2026, 9, 28) do
      render partial: "loans/hero", locals: { account: @account, as_of: as_of, projection: nil }
    end

    assert_includes rendered, I18n.l(expected, format: "%-d %b"), "the instalment on the page's date"
    assert_not_includes rendered, I18n.l(clock, format: "%-d %b"), "not the one the clock is on"
  end
end
