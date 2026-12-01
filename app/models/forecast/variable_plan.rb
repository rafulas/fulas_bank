# Fulas Bank: what the user decides about the categories of "Gastos varios",
# chosen in «Ver cálculo»:
#
#   - categories left out of the forecast altogether ("No prever"), such as
#     one-off renovations: their spending is not averaged in any month;
#   - a category planned for one month ("En noviembre, Viajes: 0 €"): that
#     month its usual spending is replaced by the amount given. Travelling is
#     usual, but not this November.
#
# A category stands for its subcategories too. Both are kept in the user's
# preferences, like the accounts left out of "Gastos varios".
class Forecast::VariablePlan
  EXCLUDED_PREFERENCE = "forecast_variable_excluded_categories".freeze
  PLANS_PREFERENCE = "forecast_variable_category_plans".freeze

  REMAINING_PREFERENCE = "forecast_variable_remaining".freeze

  # A category's amount for one month.
  Plan = Data.define(:month, :category_id, :amount)

  # What the user said is left of a line of the current month
  # (Forecast::MonthRemaining), and what was spent in it then.
  Remaining = Data.define(:month, :key, :amount, :spent)

  attr_reader :family, :user, :today

  def initialize(family, user: nil, today: Date.current)
    @family = family
    @user = user
    @today = today
  end

  # The categories chosen as left out (not their subcategories).
  def excluded_ids
    @excluded_ids ||= Array(preferences[EXCLUDED_PREFERENCE]).map(&:to_s) & category_ids
  end

  # Those categories with their subcategories: what the estimate leaves out.
  def excluded_with_children
    @excluded_with_children ||= with_children(excluded_ids)
  end

  def excluded?(category_id)
    excluded_ids.include?(category_id.to_s)
  end

  # Every plan kept for this month or a later one.
  def plans
    @plans ||= Array(preferences[PLANS_PREFERENCE]).filter_map do |item|
      month = Date.parse(item["month"].to_s).beginning_of_month
      category_id = item["category_id"].to_s
      next unless category_ids.include?(category_id) && month >= today.beginning_of_month

      Plan.new(month: month, category_id: category_id, amount: item["amount"].to_d.abs)
    rescue Date::Error
      nil
    end
  end

  def plans_for(month)
    plans.select { |plan| plan.month == month.beginning_of_month }
  end

  def plan_for(month, category_id)
    plans_for(month).find { |plan| plan.category_id == category_id.to_s }
  end

  # The categories planned for `month`, with their subcategories: the
  # month's average leaves them out, because the plan replaces them.
  def planned_ids(month)
    with_children(plans_for(month).map(&:category_id))
  end

  # What the plans add to `month`.
  def planned_total(month)
    plans_for(month).sum(&:amount).to_d
  end

  def exclude!(category_id)
    save!(EXCLUDED_PREFERENCE => (excluded_ids | [ category_id.to_s ]))
  end

  def include!(category_id)
    save!(EXCLUDED_PREFERENCE => excluded_ids - [ category_id.to_s ])
  end

  def plan!(month, category_id, amount)
    others = stored_plans.reject { |item| same?(item, month, category_id) }
    save!(PLANS_PREFERENCE => others + [ { "month" => month.beginning_of_month.iso8601, "category_id" => category_id.to_s, "amount" => amount.to_d.abs.to_s } ])
  end

  def unplan!(month, category_id)
    save!(PLANS_PREFERENCE => stored_plans.reject { |item| same?(item, month, category_id) })
  end

  def remaining_for(month, key)
    item = stored_remaining.find { |stored| same_line?(stored, month, key) }
    return unless item

    Remaining.new(month: month.beginning_of_month, key: key.to_s, amount: item["amount"].to_d, spent: item["spent"].to_d)
  end

  # Past months' figures are dropped on the way.
  def set_remaining!(month, key, amount:, spent:)
    others = current_remaining.reject { |item| same_line?(item, month, key) }
    save!(REMAINING_PREFERENCE => others + [ { "month" => month.beginning_of_month.iso8601, "key" => key.to_s,
                                               "amount" => amount.to_d.abs.to_s("F"), "spent" => spent.to_d.to_s("F") } ])
  end

  def clear_remaining!(month, key)
    save!(REMAINING_PREFERENCE => current_remaining.reject { |item| same_line?(item, month, key) })
  end

  # A category with its subcategories, as ids.
  def with_children(ids)
    ids = Array(ids).map(&:to_s)
    return [] if ids.empty?

    ids | family.categories.where(parent_id: ids).pluck(:id).map(&:to_s)
  end

  private
    def preferences
      user&.preferences || {}
    end

    def stored_plans
      Array(preferences[PLANS_PREFERENCE])
    end

    def stored_remaining
      Array(preferences[REMAINING_PREFERENCE])
    end

    def current_remaining
      stored_remaining.select { |item| item["month"].to_s >= today.beginning_of_month.iso8601 }
    end

    def same_line?(item, month, key)
      item["month"].to_s == month.beginning_of_month.iso8601 && item["key"].to_s == key.to_s
    end

    def same?(item, month, category_id)
      item["month"].to_s == month.beginning_of_month.iso8601 && item["category_id"].to_s == category_id.to_s
    end

    def category_ids
      @category_ids ||= family.categories.pluck(:id).map(&:to_s)
    end

    def save!(prefs)
      user.update_dashboard_preferences(prefs)
      @excluded_ids = @excluded_with_children = @plans = nil
    end
end
