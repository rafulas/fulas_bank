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

    get category_summaries_url

    assert_response :success
    assert_select "a[href=?]", category_summary_path(hogar, period: @controller.instance_variable_get(:@period).key)
    assert_select "p", text: "Excluido"
    assert_select "a[href=?]", category_summary_path(empty, period: @controller.instance_variable_get(:@period).key), count: 0
  end

  test "Resumen and Informes are one screen with two tabs" do
    get category_summaries_url
    assert_select "a[href=?][aria-current=true]", category_summaries_path
    assert_select "a[href=?]", reports_path

    get reports_url
    assert_response :success
    assert_select "a[href=?][aria-current=true]", reports_path
  end

  test "opens on the current month" do
    @user.update!(default_period: "last_30_days")

    get category_summaries_url

    assert_equal "current_month", @controller.instance_variable_get(:@period).key
  end

  test "index shows the figures, tags, calendar, merchants and last months" do
    get category_summaries_url

    assert_response :success
    # Fulas Bank: the rings gave way to the four figure cards.
    assert_select "[data-controller='donut-chart']", count: 0
    assert_select "h4", text: I18n.t("category_summaries.index.spent")
    assert_select "h4", text: I18n.t("category_summaries.index.income")
    assert_select "a[href=?]", new_tag_path
    assert_select "h2", text: I18n.t("category_summaries.analysis.analysis")
    # Fulas Bank: the merchants open, beside the calendar.
    assert_select "details[open]"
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
