require "test_helper"

class RoadtripsControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in @user = users(:family_admin)
  end

  test "lists the cars and motorbikes, linked from the sidebar" do
    get roadtrip_url

    assert_response :success
    assert_select "a[href='#{roadtrip_path}']"
    assert_select "##{ActionView::RecordIdentifier.dom_id(accounts(:vehicle), :roadtrip)} a[href='#{account_path(accounts(:vehicle))}']"
  end

  test "Fulas Bank: each vehicle shows its next maintenance, its actions and this year's spending" do
    vehicle = accounts(:vehicle).vehicle
    vehicle.logs.create!(kind: "fuel", date: Date.current.beginning_of_year + 10, odometer: 40_000, amount: 60, quantity: 40, currency: "USD")
    vehicle.maintenance_items.create!(name: "Cambio de aceite", interval_km: 15_000, last_done_odometer: 26_000)

    get roadtrip_url

    assert_response :success
    card = "##{ActionView::RecordIdentifier.dom_id(accounts(:vehicle), :roadtrip)}"
    assert_select card, text: /Cambio de aceite/
    assert_select "#{card} a[href='#{new_vehicle_log_path(accounts(:vehicle), kind: "fuel")}']"
    assert_select "#roadtrip_spending", text: /#{accounts(:vehicle).name}/
  end
end
