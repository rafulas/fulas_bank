require "test_helper"

class SearchesControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in @user = users(:family_admin)
  end

  test "Fulas Bank: without words, the window offers the first screens and the actions" do
    get search_url, headers: { "Turbo-Frame" => "modal" }

    assert_response :success
    assert_select "input[name=q]"
    assert_select "#search_results a[href=?]", root_path
    assert_select "#search_results a[href=?]", new_transaction_path
  end

  test "Fulas Bank: finds screens, accounts and movements by name, accents and case aside" do
    account = accounts(:depository)
    entry = account.entries.first

    get search_url(q: I18n.t("layouts.application.nav.loans_overview").downcase)
    assert_select "#search_results a[href=?]", loans_overview_path

    get search_url(q: I18n.t("layouts.application.nav.net_worth"))
    assert_select "#search_results a[href=?]", net_worth_path

    get search_url(q: account.name.first(5).downcase)
    assert_select "#search_results a[href=?]", account_path(account)

    if entry
      get search_url(q: entry.name.first(4))
      assert_select "#search_results", text: /#{Regexp.escape(entry.name)}/
    end
  end

  test "Fulas Bank: says so when nothing matches" do
    get search_url(q: "zzzz-nada")

    assert_select "#search_results p", text: /zzzz-nada/
  end

  test "Fulas Bank: the top bar opens it" do
    get root_url

    assert_select "a[href=?][data-hotkey]", search_path
  end
end
