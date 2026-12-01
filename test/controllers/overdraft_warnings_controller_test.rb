require "test_helper"

class OverdraftWarningsControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in users(:family_admin)
  end

  test "warns of a current account about to go below zero" do
    account = accounts(:depository)
    warning = OverdraftWarning::Warning.new(account: account, date: Date.current + 5.days, balance: Money.new(-25, account.currency),
                                            culprit_name: "Luz", culprit_amount: Money.new(95, account.currency), below_cushion: false)
    OverdraftWarning.any_instance.stubs(:warnings).returns([ warning ])

    get dashboard_overdraft_warning_path

    assert_response :ok
    assert_select "turbo-frame#overdraft_warning a[href='#{forecast_path(account_id: account.id)}']"
    assert_match "Luz", response.body
  end

  test "is an empty frame when there is nothing to warn about" do
    OverdraftWarning.any_instance.stubs(:warnings).returns([])

    get dashboard_overdraft_warning_path

    assert_response :ok
    assert_select "turbo-frame#overdraft_warning"
    assert_select "turbo-frame#overdraft_warning a", count: 0
  end
end
