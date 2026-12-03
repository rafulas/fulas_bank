require "application_system_test_case"

class LoanOverviewTest < ApplicationSystemTestCase
  setup do
    sign_in @user = users(:family_admin)
    @account = accounts(:loan)
    @account.loan.update!(
      subtype: "mortgage", rate_type: "fixed", interest_rate: 5.25, term_months: 360,
      start_date: 3.years.ago.to_date, down_payment: 100_000,
      insurance_rate: 0.36, insurance_rate_type: "level_term"
    )
    @account.entries.create!(
      name: "Drawdown", date: 3.years.ago.to_date, amount: 500_000, currency: "USD",
      entryable: Valuation.new(kind: "opening_anchor")
    )
    @account.update_column(:balance, 415_000)
  end

  # Fulas Bank: the ring gave way to the card above the chart, as the loan's
  # mockup: what is owed and how much of it is paid off, with its bar.
  test "the loan card shows what is owed and how much is paid off" do
    visit account_url(@account)

    within "[data-testid='loan-hero']" do
      assert_text(/outstanding/i)
      assert_text "17% paid off"
      assert_text "Next instalment"
    end
    assert_selector "[data-testid='loan-details']", text: "30 years"
  end
end
