# Fulas Bank's "Resumen": what was spent and earned in each category for a
# period, with the analysis around it (see Category::Analysis), and, for one
# category, the breakdown by subcategory.
class CategorySummariesController < ApplicationController
  include Periodable

  # Fulas Bank: Mes and Resúmenes are one screen. Without a period it is the
  # running month's recap (RecapsController#show); with one picked (a custom
  # range, a quarter…), the same layout without what only weeks and months
  # have (the report, the arrows, the close).
  def index
    unless params[:period].present? || params[:start_date].present?
      return redirect_to recap_path(Recap.for(Current.family, user: Current.user, kind: "month", date: Date.current))
    end

    @breadcrumbs = [ [ t("breadcrumbs.home"), root_path ], [ t("category_summaries.index.title"), nil ] ]
    @summary = build_summary
    @analysis = Category::Analysis.new(Current.family, period: @period, account_ids: report_account_ids)
    extras = self.class.overview_extras(Current.family, user: Current.user, analysis: @analysis, period: @period, account_ids: report_account_ids)
    @spending_split, @observations, @fixed_variable, @spending_vs_normal = extras.values_at(:spending_split, :observations, :fixed_variable, :spending_vs_normal)
  end

  # What the Resumen shows around a period's analysis, for this page and
  # the recaps.
  def self.overview_extras(family, user:, analysis:, period:, account_ids:)
    savings_flow = SavingsFlow.new(family, user: user, period: period, income: analysis.income)
    {
      spending_split: Category::SpendingSplit.new(family, range: analysis.start_date..analysis.end_date, account_ids: account_ids,
                                                  target: Category::SpendingSplit.target_for(user)),
      fixed_variable: Category::FixedVariable.new(family, account_ids: account_ids),
      observations: Category::Observations.new(analysis, savings_flow: savings_flow),
      spending_vs_normal: Category::SpendingVsNormal.new(family, account_ids: account_ids, month: analysis.end_date)
    }
  end

  def show
    @category = Current.family.categories.roots.find(params[:id])
    @breadcrumbs = [ [ t("breadcrumbs.home"), root_path ], [ t("category_summaries.index.title"), category_summaries_path ], [ @category.name, nil ] ]
    @summary = build_summary
    @own_row, @subcategory_rows = @summary.breakdown(@category)
  end

  private
    def set_period
      if params[:period].blank? && params[:start_date].blank?
        @period = Period.current_month_for(Current.family)
      else
        super
      end
    end

    def build_summary
      Category::Summary.new(Current.family, period: @period, account_ids: report_account_ids)
    end

    def report_account_ids
      @report_account_ids ||= Current.family.accounts.accessible_by(Current.user).included_in_reports.pluck(:id)
    end
end
