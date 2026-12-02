require "test_helper"

class EntriesHelperTest < ActionView::TestCase
  include EntriesHelper

  # Fulas Bank: the names the app gives trades and transfers are stored in
  # English; they are shown in the user's language.
  test "shows generated trade and transfer names in the user's language" do
    I18n.with_locale(:es) do
      assert_equal "Venta · 802 acciones de EJM.MC", entry_display_name(Entry.new(name: "Sell 802.0 shares of EJM.MC"))
      assert_equal "Compra · 0,25 acciones de BTC", entry_display_name(Entry.new(name: "Buy 0.25 shares of BTC"))
      assert_equal "Traspaso a Cuenta común", entry_display_name(Entry.new(name: "Transfer to Cuenta común"))
      assert_equal "Mercadona", entry_display_name(Entry.new(name: "Mercadona"))
    end
    assert_equal "Buy 25.0 shares of AAPL", entry_display_name(Entry.new(name: "Buy 25.0 shares of AAPL"))
  end
end
