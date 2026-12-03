require "test_helper"

class NetWorthsControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in @user = users(:family_admin)
  end

  test "Fulas Bank: Patrimonio shows the net worth, assets and debts and the balance sheet, linked from the menu" do
    get net_worth_url

    assert_response :success
    assert_select "a[href='#{net_worth_path}']"
    # Fulas Bank: as the Patrimonio mockup: one card, then what the family
    # has and owes side by side by kind of account.
    assert_select "[data-testid='net-worth-hero'] dt", text: I18n.t("net_worths.show.assets")
    assert_select "[data-testid='net-worth-hero'] dt", text: I18n.t("net_worths.show.debts")
    assert_select "[data-testid='net-worth-hero'] dt", text: I18n.t("net_worths.show.cash")
    assert_select "#netWorthChart"
    assert_select "[data-testid='net-worth-assets'] [data-testid='net-worth-group']", minimum: 1
    assert_select "[data-testid='net-worth-debts']"
    assert_select "a[href='#{loans_overview_path}']"
    assert_select "a[aria-current='true']", text: I18n.t("net_worths.show.periods.ano")
  end

  test "Fulas Bank: its periods are its own, a year by default" do
    default_period = @user.default_period

    get net_worth_url(periodo: "mes")
    assert_response :success
    assert_select "a[aria-current='true']", text: I18n.t("net_worths.show.periods.mes")

    get net_worth_url(periodo: "todo")
    assert_select "a[aria-current='true']", text: I18n.t("net_worths.show.periods.todo")
    assert_equal default_period, @user.reload.default_period, "the shared period is left as it was"
  end

  test "Fulas Bank: accounts at zero are folded apart" do
    accounts(:depository).update_columns(balance: 0)

    get net_worth_url

    assert_select "[data-testid='net-worth-zero']", text: /#{accounts(:depository).name}/
  end
end
