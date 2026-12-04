require "test_helper"

# Fulas Bank: each card's colour in «Próximos extractos».
class CreditCardColorTest < ActiveSupport::TestCase
  setup do
    @card = accounts(:credit_card).accountable
  end

  test "a card with no colour takes one of the palette" do
    @card.update!(display_color: nil)

    assert_includes CreditCard::COLORS, @card.shown_color
  end

  test "the colour is a hexadecimal, with or without the #" do
    @card.update!(display_color: "AbC123")
    assert_equal "#abc123", @card.display_color

    @card.display_color = "azul"
    assert_not @card.valid?
  end
end
