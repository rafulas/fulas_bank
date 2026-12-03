require "test_helper"

class CategorySummariesControllerTest < ActionDispatch::IntegrationTest
  include EntriesTestHelper

  setup do
    sign_in @user = users(:family_admin)
    @family = @user.family
    @family.apply_default_categories!
  end

  test "index lists the root categories with movements and hides the empty ones" do
    hogar = @family.categories.find_by!(name: "Hogar")
    create_transaction(account: accounts(:depository), amount: 40, category: hogar)
    create_transaction(account: accounts(:depository), amount: 15, category: @family.categories.find_by!(name: "Excluido"))
    empty = @family.categories.create!(name: "Sin movimientos", color: "#6471eb", lucide_icon: "shapes")

    get category_summaries_url(period: "current_month")

    assert_response :success
    assert_select "a[href=?]", category_summary_path(hogar, period: @controller.instance_variable_get(:@period).key)
    assert_select "[data-testid='recap-categories']", text: /Excluido/
    assert_select "a[href=?]", category_summary_path(empty, period: @controller.instance_variable_get(:@period).key), count: 0
  end

  test "Resumen and Informes are one screen with two tabs" do
    get category_summaries_url
    follow_redirect!
    assert_select "a[href=?][aria-current=true]", category_summaries_path
    assert_select "a[href=?]", reports_path

    get reports_url
    assert_response :success
    assert_select "a[href=?][aria-current=true]", reports_path
  end

  # Fulas Bank: Mes and Resúmenes are one screen; without a period it opens
  # on the running month's recap.
  test "opens on the current month" do
    @user.update!(default_period: "last_30_days")

    get category_summaries_url

    assert_redirected_to recap_path(Recap.for(@family, user: @user, kind: "month", date: Date.current))
  end

  test "index shows the figures, tags, calendar, merchants and last months" do
    get category_summaries_url
    follow_redirect!

    assert_response :success
    assert_select "[data-controller='donut-chart']", count: 0
    assert_select "[data-testid='recap-hero'] dt", text: I18n.t("recaps.overview.spent")
    assert_select "[data-testid='recap-hero'] dt", text: I18n.t("recaps.overview.income")
    assert_select "a[href=?]", new_tag_path
    assert_select "[data-testid='recap-more'] details", minimum: 4
    assert_select "turbo-frame#recap_report[src]"
  end

  test "a period picked by hand shows the same Resumen without the recap's own parts" do
    get category_summaries_url(period: "last_90_days")

    assert_response :success
    assert_select "[data-testid='recap-hero']"
    assert_select "turbo-frame#recap_report", count: 0
  end

  test "show breaks a category down by subcategory" do
    hogar = @family.categories.find_by!(name: "Hogar")

    get category_summary_url(hogar)

    assert_response :success
    assert_select "p", text: "Comunidad"
    assert_select "p", text: "Jardín y plantas"
  end

  test "show only accepts root categories of the family" do
    get category_summary_url(@family.categories.find_by!(name: "Comunidad"))

    assert_response :not_found
  end
end
