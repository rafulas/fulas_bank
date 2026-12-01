# Fulas Bank: what is still to be spent on variable things in the current
# month, line by line, so the "Gastos varios" line of the forecast is the sum
# of what «Ver cálculo» shows as left:
#
#   - a budget with an amount this month is one line, with all its
#     categories: budget − spent − its recurring payments still to come;
#   - a category planned for the month: its plan − spent;
#   - any other category: its usual month (the trimmed mean of its own
#     sample months) − spent.
#
# Nothing is ever below zero. The user can say what is left of a line instead
# ("No gastaré más" is zero); what is spent after saying it comes off that
# figure, so a closed line stays closed until the month ends.
class Forecast::MonthRemaining
  BUDGET_PREFIX = "budget:".freeze

  # `key` identifies the line in a link: a budget ("budget:<id>"), a
  # category id, or "none" for the movements with no category.
  # `ids` are the category ids it counts (nil for no category).
  Line = Data.define(:key, :name, :category, :group, :ids, :budget, :plan, :usual, :spent, :pending, :automatic, :override) do
    def budget?
      budget.present?
    end

    def left
      return automatic unless override

      [ override.amount - [ spent - override.spent, 0 ].max, 0 ].max
    end

    # What went over the budget.
    def excess
      budget? ? [ spent - budget, 0 ].max : 0
    end
  end

  attr_reader :estimate, :pending_by_category

  # `pending_by_category`: { category id => amount } of the recurring
  # payments the forecast still expects this month, which have lines of their
  # own.
  def initialize(estimate, pending_by_category: {})
    @estimate = estimate
    @pending_by_category = pending_by_category
  end

  def month
    estimate.today.beginning_of_month
  end

  # Budgets first, then the rest; in each, what has most left first.
  def lines
    @lines ||= begin
      budgets = budget_lines
      taken = budgets.flat_map(&:ids)
      plans = plan_lines(taken)
      taken += plans.flat_map(&:ids)

      (budgets + plans + category_lines(taken)).sort_by { |line| [ line.budget? ? 0 : 1, -line.left, line.name.to_s ] }
    end
  end

  def total
    lines.sum(0.to_d, &:left)
  end

  # A line by its key, or the one that counts the category with that id.
  def line(key)
    key = key.to_s
    lines.find { |line| line.key == key } || lines.find { |line| line.ids.include?(key) }
  end

  private
    def family
      estimate.family
    end

    def plan
      estimate.plan
    end

    def budget_lines
      source = estimate.budget_source
      return [] unless source

      month_budget = MonthBudget.new(family, user: source.user, month: month)

      source.groups.filter_map do |group|
        amount = group.limit_for(month)
        ids = source.covered_for(group)
        next unless amount.positive? && ids.any?

        spent = [ month_budget.spending_by_category(ids).values.sum(0.to_d), 0 ].max
        pending = pending_for(ids)

        build_line(key: "#{BUDGET_PREFIX}#{group.id}", name: group.name, group: group, ids: ids, budget: amount,
                   spent: spent, pending: pending, automatic: amount - spent - pending)
      end
    end

    # A subcategory's own plan goes before its main category's.
    def plan_lines(taken)
      return [] unless plan

      items = plan.plans_for(month).filter_map do |item|
        category = categories_by_id[item.category_id]
        [ item, category ] if category
      end

      items.sort_by { |_, category| category.parent_id ? 0 : 1 }.filter_map do |item, category|
        ids = plan.with_children([ category.id ]) - taken - plan.excluded_with_children
        next if ids.empty?

        taken += ids
        spent = estimate.spent_in(month, ids)

        build_line(key: category.id.to_s, name: category.name, category: category, ids: ids, plan: item.amount,
                   spent: spent, automatic: item.amount - spent)
      end
    end

    def category_lines(taken)
      samples = estimate.combined_sample_months(month)

      (estimate.category_ids_with_spending(samples + [ month ]) - taken).filter_map do |id|
        category = categories_by_id[id]
        usual = estimate.categories_monthly(month, [ id.to_s ])
        spent = estimate.spent_in(month, [ id.to_s ])
        next if usual.zero? && spent.zero?

        build_line(key: id || Forecast::VariableBreakdown::NONE, name: category&.name, category: category,
                   ids: [ id ], usual: usual, spent: spent, automatic: usual - spent)
      end
    end

    def build_line(key:, name:, ids:, spent:, automatic:, category: nil, group: nil, budget: nil, plan: nil, usual: nil, pending: 0.to_d)
      Line.new(key: key.to_s, name: name, category: category, group: group, ids: ids, budget: budget, plan: plan, usual: usual,
               spent: spent, pending: pending, automatic: [ automatic, 0 ].max.to_d.round(2),
               override: self.plan&.remaining_for(month, key.to_s))
    end

    def pending_for(ids)
      ids.sum(0.to_d) { |id| pending_by_category.fetch(id, 0.to_d) }
    end

    def categories_by_id
      @categories_by_id ||= family.categories.index_by { |category| category.id.to_s }
    end
end
