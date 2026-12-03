require "test_helper"

class LoansOverviewsControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in @user = users(:family_admin)
  end

  test "Fulas Bank: paid-off loans are listed apart, under Pagados" do
    paid = @user.family.accounts.create!(name: "Préstamo Boda pagado", balance: 0, currency: "USD", owner: @user,
                                         accountable: Loan.new(initial_balance: 26_800, interest_rate: 0, term_months: 84,
                                                               rate_type: "fixed", payment_amount: 303.57))

    get loans_overview_url

    assert_response :success
    assert_select "details", text: /#{paid.name}/
  end

  test "Fulas Bank: shows the last and next instalments and the debt plan strategy" do
    @user.family.accounts.create!(name: "Hipoteca de prueba", balance: 139_200, currency: "USD", owner: @user,
                                  accountable: Loan.new(initial_balance: 165_000, interest_rate: 2.45, term_months: 240,
                                                        rate_type: "fixed", payment_amount: 850, start_date: 2.years.ago.to_date))

    get loans_overview_url

    assert_response :success
    assert_select "[data-testid='loans-installments'] h2", text: I18n.t("loans_overviews.show.installments")
    assert_select "[data-testid='loans-installments'] p", text: /Hipoteca de prueba/, minimum: 2
    assert_select "[data-testid='loans-plan'] strong", text: I18n.t("debt_plans.strategies.avalanche.name")
    assert_select "[data-testid='loans-hero']"
    assert_select "[data-testid='loans-list'] a[data-testid='loan-row']", minimum: 1
  end

  test "Fulas Bank: a loan taken out of the pay is marked as such" do
    category = @user.family.categories.first
    @user.family.accounts.create!(name: "Préstamo de empresa", balance: 5_000, currency: "USD", owner: @user,
                                  accountable: Loan.new(initial_balance: 8_000, interest_rate: 0, term_months: 48,
                                                        rate_type: "fixed", payment_amount: 166.67, start_date: 1.year.ago.to_date,
                                                        payroll_deducted: true, payroll_expense_category: category))

    get loans_overview_url

    assert_response :success
    assert_select "span", text: I18n.t("loans_overviews.show.payroll_short")
  end
end
