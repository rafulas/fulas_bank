class UI::AccountPage < ApplicationComponent
  attr_reader :account, :chart_view, :chart_period, :loan_chart, :as_of, :statement_coverage, :statements,
              :reconciliation_statuses, :can_manage_statements

  renders_one :activity_feed, ->(feed_data:, pagy:, search:) { UI::Account::ActivityFeed.new(feed_data: feed_data, pagy: pagy, search: search) }

  # `loan_chart` is the Loan::PayoffChart payload the controller built for a
  # loan account, nil for every other type and for a loan with no schedule.
  # `as_of` is the page's one reference date, captured by the controller.
  # `loan_projection` is the projection the controller already built for the
  # chart, so the Schedule tab's forecast card does not simulate it again.
  def initialize(account:, chart_view: nil, chart_period: nil, loan_chart: nil, as_of: Date.current, active_tab: nil,
                 statement_coverage: nil, statements: [], reconciliation_statuses: {}, can_manage_statements: false,
                 loan_projection: nil)
    @account = account
    @chart_view = chart_view
    @chart_period = chart_period
    @loan_chart = loan_chart
    @loan_projection = loan_projection
    @as_of = as_of
    @active_tab = active_tab
    @statement_coverage = statement_coverage
    @statements = statements
    @reconciliation_statuses = reconciliation_statuses
    @can_manage_statements = can_manage_statements
  end

  def id
    dom_id(account, :container)
  end

  def broadcast_channel
    account
  end

  def broadcast_refresh!
    Turbo::StreamsChannel.broadcast_replace_to(broadcast_channel, target: id, renderable: self, layout: false)
  end

  def title
    account.name
  end

  def subtitle
    # Fulas Bank: a vehicle's type, year, plate and fuel under its name.
    return helpers.vehicle_subtitle(account, with_fuel: true).presence if vehicle?
    # Fulas Bank: a loan's kind, rate, payment day and linked asset.
    return helpers.loan_subtitle(account, as_of: as_of) if loan?
    return nil unless account.property?

    account.property.address
  end

  def active_tab
    tabs.find { |tab| tab == @active_tab&.to_sym } || tabs.first
  end

  def tabs
    base_tabs = case account.accountable_type
    when "Investment", "Crypto"
      # Fulas Bank: the performance overview (value, gain and return by
      # period) first, like the bank's own page.
      [ :overview, :holdings ]
    when "Loan"
      account.loan.amortizable? ? [ :overview, :schedule, :payments ] : [ :overview, :payments ]
    when "Property"
      [ :overview, :expenses ]
    when "Vehicle"
      [ :overview, :refuels, :workshop, :running_costs ]
    when "CreditCard"
      # Fulas Bank: the monthly statement first, once the card has its days.
      account.credit_card.statement_cycle.configured? ? [ :card_statement, :activity ] : [ :activity ]
    else
      [ :activity ]
    end

    # Fulas Bank: an investment account's statements tab only ever said
    # «Faltante»; its money is in its movements and positions. Neither has
    # a vehicle's: its money is in its logbook. Both reach «Extractos» from
    # the account menu, which opens it as a tab of its own. A loan's neither:
    # its money is in its schedule and its payments.
    return base_tabs if (investment? || vehicle? || loan?) && @active_tab.to_s != "statements"

    base_tabs + [ :statements ]
  end

  # Fulas Bank: investment and crypto accounts open with their value, gain
  # and «Evolución» chart instead of the account chart, which said the same
  # with less detail.
  def investment?
    account.accountable_type.in?(%w[Investment Crypto])
  end

  # Fulas Bank: a vehicle opens with its value, costs and figures instead
  # of the account chart, which only drew its estimated value.
  def vehicle?
    account.accountable_type == "Vehicle"
  end

  # Fulas Bank: a loan opens with what is owed, when it ends and its next
  # instalment above the balance chart.
  def loan?
    account.accountable_type == "Loan"
  end

  def fx_coverage_start_date
    return @fx_coverage_start_date if defined?(@fx_coverage_start_date)

    result = nil
    if account.family.present? && account.currency != account.family.currency
      pair = ExchangeRatePair.for_pair(from: account.currency, to: account.family.currency)
      if pair.first_provider_rate_on.present?
        oldest_entry = account.entries.minimum(:date)
        if oldest_entry.present? && oldest_entry < pair.first_provider_rate_on
          result = pair.first_provider_rate_on
        end
      end
    end

    @fx_coverage_start_date = result
  end

  # The controller's projection when it built one; otherwise built here, once
  # per render, for callers that construct the page without it.
  def loan_projection
    @loan_projection ||= account.loan.payoff_projection(as_of: as_of)
  end

  # Built once per render and shared by the vehicle's tabs, which are all in
  # the page at once.
  def vehicle_logbook
    @vehicle_logbook ||= account.vehicle.logbook(as_of: as_of)
  end

  def tab_content_for(tab)
    case tab
    when :activity
      activity_feed
    when :overview
      # Fulas Bank: loans, investments, vehicles and properties have no
      # Activity tab; their movements close the overview. An old
      # `?tab=activity` link falls back to this first tab.
      # Fulas Bank: an investment's figures and chart sit above the tabs; its
      # «Resumen» is the positions and the movements.
      return safe_join([ render("investments/positions_summary", account: account), content_tag(:div, activity_feed.to_s, class: "mt-4") ]) if investment?
      # Fulas Bank: a vehicle's money is in its logbook; its account
      # movements were only the opening value. Its value is updated from
      # the account menu.
      return overview_content if vehicle?

      safe_join([ overview_content, content_tag(:div, activity_feed.to_s, class: "mt-4") ])
    when :refuels, :workshop, :running_costs
      render "vehicles/tabs/#{tab}", account: account, logbook: vehicle_logbook
    when :expenses
      render "properties/tabs/expenses", account: account, summary: Property::ExpenseSummary.new(account.property, as_of: as_of)
    when :holdings
      # Accountable is responsible for implementing the partial in the correct folder
      render "#{account.accountable_type.downcase.pluralize}/tabs/#{tab}", account: account
    when :schedule
      render "loans/tabs/schedule", account: account, as_of: as_of, projection: loan_projection
    when :payments
      render_payments_tab
    when :statements
      render_statement_tab
    when :card_statement
      render "credit_cards/tabs/statement", account: account, cycle: CreditCard::Cycle.new(account, today: as_of)
    end
  end

  def overview_content
    # Accountable is responsible for implementing the partial in the correct
    # folder. The loan's tab shows date-sensitive figures and takes the
    # page's one reference date, like its Schedule tab.
    locals = { account: account }
    locals[:as_of] = as_of if account.accountable_type == "Loan"
    locals[:logbook] = vehicle_logbook if account.accountable_type == "Vehicle"
    if investment?
      return render("investments/tabs/overview", account: account, performance: Investment::Performance.new(account, today: as_of))
    end

    render "#{account.accountable_type.downcase.pluralize}/tabs/overview", **locals
  end

  # Loaded when opened, like the statements tab: finding candidate payments
  # searches the family's movements, which no other tab needs.
  def render_payments_tab
    frame_id = dom_id(account, :payments_tab)
    return turbo_frame_tag(frame_id) { render("loans/tabs/payments", account: account) } if active_tab == :payments

    turbo_frame_tag frame_id, src: helpers.account_path(account, tab: "payments"), loading: :lazy
  end

  def render_statement_tab
    return render "accounts/show/statements_frame", **statement_tab_locals if statement_tab_loaded?

    turbo_frame_tag statement_tab_frame_id, src: helpers.account_path(account, tab: "statements"), loading: :lazy
  end

  def statement_tab_loaded?
    statement_coverage.present?
  end

  def statement_tab_frame_id
    dom_id(account, :statements_tab)
  end

  def statement_tab_locals
    {
      account: account,
      coverage: statement_coverage,
      statements: statements,
      reconciliation_statuses: reconciliation_statuses,
      can_manage_statements: can_manage_statements
    }
  end
end
