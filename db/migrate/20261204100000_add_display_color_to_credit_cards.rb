# Fulas Bank: a colour of the user's choosing for each card, so the cards in
# «Próximos extractos» are told apart at a glance.
class AddDisplayColorToCreditCards < ActiveRecord::Migration[8.1]
  def change
    add_column :credit_cards, :display_color, :string
  end
end
