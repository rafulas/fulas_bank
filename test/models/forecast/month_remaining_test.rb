require "test_helper"

class Forecast::MonthRemainingTest < ActiveSupport::TestCase
  include EntriesTestHelper

  setup do
    @family = families(:dylan_family)
    @user = users(:family_admin)
    @today = Date.new(2026, 10, 26)
    @month = @today.beginning_of_month
    @account = Account.create!(family: @family, owner: @user, name: "Queda checking", balance: 1_000,
                               currency: "USD", accountable: Depository.new, status: "active")
    @food = @family.categories.create!(name: "Súper queda", color: "#000000")
  end

  test "a budget leaves what it has not spent, less the bills still to come" do
    group = budget_group(600)
    spend(345, @month + 4)

    line = remaining(pending: { @food.id.to_s => BigDecimal("55") }).line("budget:#{group.id}")

    assert_equal BigDecimal("345"), line.spent
    assert_equal BigDecimal("200"), line.left
  end

  test "an overspent budget leaves nothing" do
    budget_group(100)
    spend(130, @month + 4)

    line = remaining.line(@food.id)

    assert_equal 0, line.left
    assert_equal BigDecimal("30"), line.excess
  end

  test "a category without a budget leaves its usual month less what was spent" do
    spend(300, Date.new(2026, 9, 5))
    spend(120, @month + 4)

    assert_equal BigDecimal("180"), remaining.total
  end

  test "a closed line stays closed, and another figure goes down with what is spent afterwards" do
    group = budget_group(600)
    spend(345, @month + 4)
    key = "budget:#{group.id}"

    variable_plan.set_remaining!(@month, key, amount: 0, spent: 345)
    spend(50, @month + 20)
    assert_equal 0, remaining.line(key).left

    variable_plan.set_remaining!(@month, key, amount: 80, spent: 395)
    spend(30, @month + 21)
    assert_equal BigDecimal("50"), remaining.line(key).left

    variable_plan.clear_remaining!(@month, key)
    assert_equal BigDecimal("175"), remaining.line(key).left
  end

  test "a category planned for the month leaves the plan less what was spent" do
    variable_plan.plan!(@month, @food.id, 100)
    spend(40, @month + 4)

    assert_equal BigDecimal("60"), remaining.line(@food.id).left
  end

  private
    def variable_plan
      Forecast::VariablePlan.new(@family, user: @user.reload, today: @today)
    end

    def remaining(pending: {})
      plan = variable_plan
      estimate = Forecast::VariableEstimate.new(@family, accounts: [ @account ], today: @today, plan: plan,
                                                budget_source: Forecast::BudgetSource.for_plan(plan, today: @today))
      Forecast::MonthRemaining.new(estimate, pending_by_category: pending)
    end

    def budget_group(amount)
      group = @family.budget_groups.create!(name: "Súper")
      group.group_categories.create!(category: @food)
      group.set_limit_from!(@month, amount)
      group
    end

    def spend(amount, date)
      create_transaction(account: @account, name: "Compra", amount: amount, date: date, category: @food)
    end
end
