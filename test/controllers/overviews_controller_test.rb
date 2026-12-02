require "test_helper"

class OverviewsControllerTest < ActionDispatch::IntegrationTest
  include EntriesTestHelper

  setup do
    sign_in @user = users(:family_admin)
  end

  test "an investment account opens on its performance overview" do
    get account_url(accounts(:investment))

    assert_response :success
    assert_match I18n.t("investments.tabs.overview.gain_ytd"), response.body
    assert_select "##{dom_id(accounts(:investment), "entries")}"
  end

  test "the loans page lists each loan with what is still owed" do
    get loans_overview_url

    assert_response :success
    assert_select "a[href=?]", account_path(accounts(:loan))
    assert_match accounts(:loan).name, response.body
  end

  test "the investments page lists each investment account" do
    get investments_overview_url

    assert_response :success
    assert_select "a[href=?]", account_path(accounts(:investment))
  end

  test "Fulas Bank: each account's positions show quantity and price and offer a new trade" do
    get investments_overview_url

    assert_response :success
    assert_select "a[href=?]", new_trade_path(account_id: accounts(:investment).id)
    assert_select "p", text: /×/
  end

  test "Fulas Bank: how the figures are worked out is folded, and the accounts are a list before the positions" do
    get investments_overview_url

    assert_response :success
    assert_select "details summary", text: /#{Regexp.escape(I18n.t("investments_overviews.show.how_calculated"))}/
    assert_select "#investment-accounts a[href=?]", account_path(accounts(:investment))
    body = response.body
    assert_operator body.index("investment-accounts"), :<, body.index("investment-holdings")
  end

  test "the investments page refreshes the prices of every share in one go" do
    InvestmentsOverview::PriceRefresh.any_instance.expects(:run)
      .returns(InvestmentsOverview::PriceRefresh::Result.new(updated: %w[AAPL], failed: []))

    get investments_overview_url
    assert_select "form[action=?]", refresh_prices_investments_overview_path

    post refresh_prices_investments_overview_url

    assert_redirected_to investments_overview_url
    assert_equal I18n.t("investments_overviews.refresh_prices.success", count: 1), flash[:notice]
  end

  test "the forecast table opens on its own in a wide dialog" do
    get table_forecast_url(period: "1y")

    assert_response :success
    assert_select "table thead th", minimum: 4
  end
end
