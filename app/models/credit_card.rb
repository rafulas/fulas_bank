class CreditCard < ApplicationRecord
  include Accountable

  DEFAULT_SUBTYPE = "credit_card"

  # Fulas Bank: the account the monthly statement is charged to, and the
  # statement's closing and payment days (see CreditCard::Cycle).
  belongs_to :payment_account, class_name: "Account", optional: true

  validates :statement_closing_day, :payment_day, numericality: { only_integer: true, in: 1..31 }, allow_nil: true
  validates :consolidation_days, numericality: { only_integer: true, in: 0..10 }
  validate :payment_account_in_the_family
  # Fulas Bank: the card's own colour, in hexadecimal (#RRGGBB).
  validates :display_color, format: { with: /\A#\h{6}\z/ }, allow_blank: true
  normalizes :display_color, with: ->(value) { value.to_s.strip.then { |hex| hex.start_with?("#") || hex.empty? ? hex : "##{hex}" }.downcase.presence }

  # Fulas Bank: the colours a card takes when none was chosen, one per card
  # in the family's order, so no two are alike while there are colours left.
  COLORS = %w[#2563eb #0f8a5f #c2620a #9333ea #db2777 #0891b2 #65a30d #b45309].freeze

  # The colour the card is shown in: the one chosen, or one of COLORS.
  def shown_color
    display_color.presence || begin
      ids = CreditCard.joins(:account).where(accounts: { family_id: account.family_id }).order(:created_at, :id).pluck(:id)
      COLORS[(ids.index(id) || 0) % COLORS.size]
    end
  end

  def statement_cycle
    CreditCard::Cycle.new(account)
  end

  SUBTYPES = {
    "credit_card" => { short: "Credit Card", long: "Credit Card" }
  }.freeze

  class << self
    def color
      "#F13636"
    end

    def icon
      "credit-card"
    end

    def classification
      "liability"
    end
  end

  def available_credit_money
    available_credit ? Money.new(available_credit, account.currency) : nil
  end

  def minimum_payment_money
    minimum_payment ? Money.new(minimum_payment, account.currency) : nil
  end

  def annual_fee_money
    annual_fee ? Money.new(annual_fee, account.currency) : nil
  end

  private
    def payment_account_in_the_family
      return if payment_account.nil?
      return if account.nil? || (payment_account.family_id == account.family_id && payment_account.accountable_type == "Depository")

      errors.add(:payment_account, :invalid)
    end
end
