require "test_helper"

class NetWorthsControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in @user = users(:family_admin)
  end

  test "Fulas Bank: Patrimonio shows the net worth, assets and debts and the balance sheet, linked from the menu" do
    get net_worth_url

    assert_response :success
    assert_select "a[href='#{net_worth_path}']"
    assert_select "h4", text: I18n.t("net_worths.show.assets")
    assert_select "h4", text: I18n.t("net_worths.show.debts")
    assert_select "#net-worth-chart"
    assert_select "#balance-sheet"
    assert_select "a[href='#{loans_overview_path}']"
  end
end
