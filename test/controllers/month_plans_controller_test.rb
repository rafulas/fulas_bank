require "test_helper"

class MonthPlansControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in @user = users(:family_admin)
  end

  test "shows this month's budgets and recurring movements" do
    get month_plan_url

    assert_response :success
    assert_select "h2", text: I18n.t("month_plans.show.budgets")
    assert_select "h2", text: I18n.t("month_plans.show.recurring")
    assert_select "a[href=?]", month_plan_path(month: (Date.current.beginning_of_month << 1).strftime("%Y-%m"))
  end

  test "shows the recurring payments as a timeline" do
    get month_plan_url(view: "timeline")

    assert_response :success
    assert_select "#payments-timeline"
    assert_select "a[aria-current='true']", text: I18n.t("month_plans.show.views.timeline")
  end

  test "goes to another month, and ignores a malformed one" do
    get month_plan_url(month: "2026-03")
    assert_response :success
    assert_match I18n.l(Date.new(2026, 3, 1), format: "%B %Y"), response.body
    # Fulas Bank: the month grid offers every month of that year.
    assert_select "#month-picker a[href=?]", month_plan_path(month: "2026-07")
    assert_select "#month-picker a[aria-current='date']", count: 1

    get month_plan_url(month: "nonsense")
    assert_response :success
  end

  test "Fulas Bank: the month's figures, how many bills are paid and the bills filtered by state" do
    get month_plan_url

    assert_response :success
    assert_select "h4", text: I18n.t("month_plans.show.income")
    assert_select "h4", text: I18n.t("month_plans.show.bills")
    assert_select "a[href=?]", month_plan_path(month: Date.current.strftime("%Y-%m"), estado: "pending"), text: I18n.t("month_plans.show.filters.pending")

    get month_plan_url(estado: "paid")

    assert_response :success
    assert_select "a[aria-current='true']", text: I18n.t("month_plans.show.filters.paid")
  end

  test "Fulas Bank: compares the last months, and says where the income went when there was any" do
    get month_plan_url

    assert_response :success
    assert_select "#compare_periods [role=img]"
  end
end
