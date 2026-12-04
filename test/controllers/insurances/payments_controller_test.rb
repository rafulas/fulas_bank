require "test_helper"

class Insurances::PaymentsControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in users(:family_admin)
    @family = families(:dylan_family)
    @checking = accounts(:depository)
    @due = Date.current - 10
    @insurance = @family.insurances.create!(
      name: "Seguro Cupra", kind: "car", payment_frequency: "custom",
      installments: [ { "date" => @due.iso8601, "amount" => "150" } ]
    )
    @charge = @checking.entries.create!(name: "MAPFRE", date: @due, amount: 150, currency: "USD", entryable: Transaction.new)
  end

  test "links an instalment to its charge, shows it on both sides and undoes it" do
    # Fulas Bank: the instalments are on the policy's own view.
    get insurance_path(@insurance)
    assert_select "form[action=?]", link_insurance_payment_path(@insurance, @due.iso8601, entry_id: @charge.id, from: "policy")

    post link_insurance_payment_path(@insurance, @due.iso8601, entry_id: @charge.id)
    payment = @insurance.insurance_payments.find_by!(due_on: @due)
    assert payment.paid?
    assert_equal @charge, payment.entry

    get transaction_path(@charge)
    assert_select "a[href=?]", insurance_path(@insurance)

    delete clear_insurance_payment_path(@insurance, @due.iso8601)
    assert_not payment.reload.paid?
  end

  test "from the policy's form it answers in place, redrawing the instalments" do
    post link_insurance_payment_path(@insurance, @due.iso8601, entry_id: @charge.id, from: "policy"), as: :turbo_stream

    assert_response :success
    assert_equal "text/vnd.turbo-stream.html", response.media_type
    assert_includes response.body, %(target="#{ActionView::RecordIdentifier.dom_id(@insurance, :payments)}")
    assert_includes response.body, clear_insurance_payment_path(@insurance, @due.iso8601, from: "policy")
    assert @insurance.insurance_payments.find_by!(due_on: @due).paid?
  end

  test "marks an instalment paid without a charge" do
    post mark_paid_insurance_payment_path(@insurance, @due.iso8601)

    assert @insurance.insurance_payments.find_by!(due_on: @due).paid_manually?
  end

  test "only the policy's instalment days exist" do
    post mark_paid_insurance_payment_path(@insurance, (@due + 1).iso8601)

    assert_response :not_found
  end

  test "an insurance charge with a surcharge can be linked from the movement" do
    category = @family.categories.create!(name: "Seguros", color: "#000000", lucide_icon: "shield")
    surcharged = @checking.entries.create!(name: "ESTARSEGURO", date: @due, amount: 232, currency: "USD",
      entryable: Transaction.new(category: category))

    get transaction_path(surcharged)

    assert_select "form[action=?]", link_insurance_payment_path(@insurance, @due.iso8601, entry_id: surcharged.id, from: "movement")
  end

  test "another charge of a very different amount is not offered" do
    other = @checking.entries.create!(name: "SUPER", date: @due, amount: 232, currency: "USD", entryable: Transaction.new)

    get transaction_path(other)

    assert_select "form[action=?]", link_insurance_payment_path(@insurance, @due.iso8601, entry_id: other.id, from: "movement"), count: 0
  end
end
