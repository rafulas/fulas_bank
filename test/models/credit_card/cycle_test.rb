require "test_helper"

class CreditCard::CycleTest < ActiveSupport::TestCase
  include EntriesTestHelper

  setup do
    @family = families(:empty)
    @bank = @family.accounts.create!(name: "Banco principal", balance: 5_000, currency: "EUR", accountable: Depository.new)
    @card = @family.accounts.create!(name: "Tarjeta principal", balance: 0, currency: "EUR",
                                     accountable: CreditCard.new(statement_closing_day: 31, payment_day: 5, payment_account: @bank))
  end

  test "a month's purchases are charged on the 5th, or the working day before" do
    spend(345.67, Date.new(2026, 8, 12))
    spend(1_000, Date.new(2026, 8, 20))

    statement = cycle.statement(Date.new(2026, 8, 1))

    assert_equal Date.new(2026, 8, 31), statement.closes_on
    assert_equal Date.new(2026, 8, 1), statement.opens_on
    # Saturday 5 September 2026 -> Friday the 4th.
    assert_equal Date.new(2026, 9, 4), statement.charged_on
    assert_equal BigDecimal("1345.67"), statement.amount
  end

  test "a purchase on a weekend at the end of the month goes to the next statement, and so can any by hand" do
    weekend = spend(50, Date.new(2026, 10, 31)) # Saturday
    late = spend(20, Date.new(2026, 10, 28))
    late.entryable.update!(next_card_statement: true)

    assert_equal 0, cycle.statement(Date.new(2026, 10, 1)).amount
    assert_equal [ late, weekend ].map(&:id).sort, cycle.statement(Date.new(2026, 11, 1)).entries.map(&:id).sort
  end

  test "money sent out of the card (a Revolut top-up) is charged; a payment into it is not a purchase" do
    revolut = @family.accounts.create!(name: "Revolut", balance: 0, currency: "EUR", accountable: Depository.new)
    spend(40, Date.new(2026, 10, 7))
    Transfer::Creator.new(family: @family, source_account_id: @card.id, destination_account_id: revolut.id,
                          date: Date.new(2026, 10, 23), amount: 10).create
    Transfer::Creator.new(family: @family, source_account_id: @bank.id, destination_account_id: @card.id,
                          date: Date.new(2026, 10, 12), amount: 25).create

    statement = cycle.statement(Date.new(2026, 10, 1))

    assert_equal BigDecimal("50"), statement.purchases
    assert_equal 2, statement.entries.size
  end

  test "consolidation days move late purchases to the next statement" do
    @card.credit_card.update!(consolidation_days: 2)
    spend(30, Date.new(2026, 10, 29)) # Thursday: booked Monday 2 November

    assert_equal BigDecimal("30"), cycle.statement(Date.new(2026, 11, 1)).amount
  end

  test "a purchase paid in instalments leaves the statement, and is charged apart" do
    purchase = spend(345.67, Date.new(2026, 9, 12))
    spend(1_000, Date.new(2026, 9, 20))
    financing = CardFinancing.from_entry(purchase)
    financing.update!(installments_count: 9, installment_amount: 39.5, fee_amount: 2.5)

    assert_equal BigDecimal("1000"), cycle.statement(Date.new(2026, 9, 1)).amount

    charges = financing.charges(cycle)
    assert_equal [ Date.new(2026, 10, 5), BigDecimal("2.5"), :fee ], [ charges.first.date, charges.first.amount, charges.first.kind ]
    assert_equal Date.new(2026, 11, 5), charges.second.date
    assert_equal Date.new(2027, 7, 5), charges.last.date
    assert_equal 10, charges.size
    assert_not financing.mismatch?
    assert_equal BigDecimal("12.33"), financing.cost.round(2)
  end

  test "flags instalments that do not cover the purchase" do
    purchase = spend(345.67, Date.new(2026, 9, 12))
    financing = CardFinancing.from_entry(purchase)
    financing.assign_attributes(installments_count: 9, installment_amount: 35.58)

    assert financing.mismatch?
  end

  test "the forecast charges the open statement and the instalments in the payment account" do
    today = Date.new(2026, 10, 15)
    spend(200, Date.new(2026, 10, 3))
    purchase = spend(345.67, Date.new(2026, 9, 12))
    CardFinancing.from_entry(purchase).update!(installments_count: 9, installment_amount: 39.5, fee_amount: 2.5)

    forecast = Forecast.new(@family, accounts: [ @bank ], card_accounts: [ @card ], through: Date.new(2026, 12, 31),
                                     include_variable: false, today: today)
    card_flows = forecast.flows.select { |flow| flow.source == :card }

    statement = card_flows.find { |flow| flow.date == Date.new(2026, 11, 5) && flow.amount == BigDecimal("200") }
    assert statement, "the October statement, charged on 5 November"
    assert_equal @bank, statement.account
    assert_equal [ Date.new(2026, 11, 5), Date.new(2026, 12, 4) ], card_flows.select { |flow| flow.amount == BigDecimal("39.5") }.map(&:date)
  end

  test "a statement whose payment day has passed is still expected until the bank's movements of that day are imported" do
    today = Date.new(2026, 10, 15)
    spend(120, Date.new(2026, 9, 12))
    create_transaction(account: @bank, name: "Último importado", amount: 10, date: Date.new(2026, 10, 2), currency: "EUR")

    line = card_statement_lines(today).find { |flow| flow.amount == BigDecimal("120") }
    assert line, "the September statement, due on 5 October, is still expected"
    assert_equal today + 1, line.date
    assert_equal @bank, line.account

    create_transaction(account: @bank, name: "Recibo tarjeta", amount: 120, date: Date.new(2026, 10, 5), currency: "EUR")

    assert_not card_statement_lines(today).any? { |flow| flow.amount == BigDecimal("120") }
  end

  test "the next charge is the closed statement still to be charged, then the open one" do
    spend(120, Date.new(2026, 9, 12))
    spend(80, Date.new(2026, 10, 3))

    upcoming = CreditCard::Upcoming.new(@card, today: Date.new(2026, 10, 2))
    assert_equal BigDecimal("120"), upcoming.next_charge.amount
    assert_equal Date.new(2026, 10, 5), upcoming.pending.charged_on
    assert_equal BigDecimal("80"), upcoming.current.amount

    later = CreditCard::Upcoming.new(@card, today: Date.new(2026, 10, 15))
    assert_nil later.pending
    assert_equal BigDecimal("80"), later.next_charge.amount
  end

  test "the next charge adds every instalment charged that month, whatever the day" do
    deferred = spend(300, Date.new(2026, 9, 10))
    CardFinancing.from_entry(deferred).update!(installments_count: 3, installment_amount: 101)
    other = spend(40, Date.new(2026, 9, 20))
    CardFinancing.from_entry(other).update!(installments_count: 2, installment_amount: 20, first_installment_on: Date.new(2026, 11, 6))
    spend(80, Date.new(2026, 10, 3))

    upcoming = CreditCard::Upcoming.new(@card, today: Date.new(2026, 10, 15))
    assert_equal BigDecimal("80"), upcoming.next_charge.amount
    assert_equal [ 101, 20 ].map { |amount| BigDecimal(amount) }, upcoming.installments.map(&:amount)
    assert_equal BigDecimal("201"), upcoming.total_amount
    assert_equal BigDecimal("343"), upcoming.pending_financed
    assert_equal 2, upcoming.financings_count
  end

  # Fulas Bank: with a closed statement still waiting, the open one is paid
  # after it, with the instalments of its own month.
  test "the later charge is the open statement plus its month's instalments" do
    spend(120, Date.new(2026, 9, 12))
    spend(80, Date.new(2026, 10, 1))
    other = spend(40, Date.new(2026, 9, 20))
    CardFinancing.from_entry(other).update!(installments_count: 2, installment_amount: 20, first_installment_on: Date.new(2026, 11, 6))

    upcoming = CreditCard::Upcoming.new(@card, today: Date.new(2026, 10, 2))
    assert_equal Date.new(2026, 10, 5), upcoming.next_charge.charged_on
    assert_equal upcoming.current, upcoming.later_charge
    assert_equal BigDecimal("100"), upcoming.later_amount

    assert_nil CreditCard::Upcoming.new(@card, today: Date.new(2026, 10, 15)).later_charge
  end

  private
    def card_statement_lines(today)
      Forecast.new(@family, accounts: [ @bank ], card_accounts: [ @card ], through: Date.new(2026, 12, 31), include_variable: false, today: today)
              .flows.select { |flow| flow.source == :card }
    end

    def cycle(today: Date.new(2026, 10, 15))
      CreditCard::Cycle.new(@card, today: today)
    end

    def spend(amount, date)
      create_transaction(account: @card, name: "Compra", amount: amount, date: date, currency: "EUR")
    end
end
