# Fulas Bank: the «Buscar» window: the screens and actions whose name has
# the words typed, and the user's movements, accounts and categories that
# do. Movements and accounts are only those the user can see.
class AppSearch
  LIMIT = 5
  MIN_LENGTH = 2

  # The screens, by their name in the menu (layouts.application.nav.*), and
  # the route each one opens.
  SCREENS = {
    "home" => :root_path,
    "transactions" => :transactions_path,
    "summary" => :category_summaries_path,
    "month_plan" => :month_plan_path,
    "recurring" => :recurring_transactions_path,
    "forecast" => :forecast_path,
    "subscriptions" => :subscription_costs_path,
    "net_worth" => :net_worth_path,
    "loans_overview" => :loans_overview_path,
    "investments_overview" => :investments_overview_path,
    "roadtrip" => :roadtrip_path,
    "insurances" => :insurances_path,
    "deadlines" => :deadlines_path
  }.freeze

  # The things to do, by their name in searches.show.actions.*.
  ACTIONS = {
    "new_transaction" => :new_transaction_path,
    "import" => :new_import_path,
    "categorize" => :transactions_categorize_path,
    "new_account" => :new_account_path
  }.freeze

  Link = Data.define(:key, :name, :route)

  attr_reader :query

  def initialize(family, user:, query:)
    @family = family
    @user = user
    @query = query.to_s.strip
  end

  def searching?
    query.length >= MIN_LENGTH
  end

  def screens
    links(SCREENS, "layouts.application.nav")
  end

  def actions
    links(ACTIONS, "searches.show.actions")
  end

  def entries
    return [] unless searching?

    @family.entries.where(account_id: @user.accessible_accounts.visible.select(:id))
           .where("entries.name ILIKE ?", pattern)
           .includes(:account).order(date: :desc).limit(LIMIT).to_a
  end

  def accounts
    return [] unless searching?

    @user.accessible_accounts.visible.where("accounts.name ILIKE ?", pattern).alphabetically.limit(LIMIT).to_a
  end

  def categories
    return [] unless searching?

    @family.categories.where("categories.name ILIKE ?", pattern).includes(:parent).order(:name).limit(LIMIT).to_a
  end

  def none?
    searching? && [ screens, actions, entries, accounts, categories ].all?(&:empty?)
  end

  private
    # Without words, every screen and action; with them, those whose name has
    # them, accents and case aside.
    def links(table, scope)
      all = table.map { |key, route| Link.new(key: key, name: I18n.t("#{scope}.#{key}"), route: route) }
      return all.first(LIMIT) if query.blank?

      words = normalize(query)
      all.select { |link| normalize(link.name).include?(words) }
    end

    def normalize(text)
      I18n.transliterate(text.to_s).downcase
    end

    def pattern
      "%#{ActiveRecord::Base.sanitize_sql_like(query)}%"
    end
end
