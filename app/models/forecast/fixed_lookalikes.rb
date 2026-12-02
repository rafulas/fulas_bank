# Fulas Bank: charges that look like a payment the forecast already expects
# on its own line, so "Gastos varios" does not count them again.
#
# A charge only leaves "Gastos varios" for sure when it is linked to its
# recurring payment or insurance policy. Older charges, imported before the
# recurring payment existed or never confirmed, stay as variable spending,
# and the forecast would then expect them twice: once as their own line
# (the electricity bill, the car insurance) and once inside the average.
#
# So a charge the user has not typed as variable is left out when it is
# like:
#   - an active recurring payment of the family (not income, not a
#     transfer): the same merchant, or the same name (or one starting with
#     the other), for about its amount (within TOLERANCE, or its usual
#     range when it varies);
#   - an instalment of an active insurance policy: a charge InsuranceLinker
#     would propose for it, over the months the estimate looks back at.
#
# The ids are worked out once and kept a while (they change only when the
# movements, the recurring payments or the policies do).
class Forecast::FixedLookalikes
  TOLERANCE = BigDecimal("0.15")
  # Shorter names ("Bizum") would match too much as the start of another.
  MIN_PREFIX_LENGTH = 8

  def self.entry_ids(family, today: Date.current)
    memo = (Current.forecast_fixed_lookalikes ||= {})
    memo[[ family.id, today ]] ||= cached_entry_ids(family, today)
  end

  def self.cached_entry_ids(family, today)
    key = [ "forecast/fixed_lookalikes/v1", family.id, today.beginning_of_month,
            family.entries.maximum(:updated_at).to_i,
            family.recurring_transactions.maximum(:updated_at).to_i,
            family.insurances.maximum(:updated_at).to_i ]
    Rails.cache.fetch(key, expires_in: 12.hours) { new(family, today: today).entry_ids }
  end

  attr_reader :family, :today

  def initialize(family, today: Date.current)
    @family = family
    @today = today
  end

  def entry_ids
    (recurring_ids + insurance_ids).uniq
  end

  # The first day the estimate's samples reach: the same month three years
  # back (see TrimmedMonthlyAverage).
  def from
    today.beginning_of_month.advance(years: -TrimmedMonthlyAverage::SAME_MONTH_YEARS, months: -1)
  end

  private
    def spending
      family.entries
            .where(entryable_type: "Transaction", excluded: false, date: from..today)
            .where("entries.amount > 0")
            .joins("INNER JOIN transactions ON transactions.id = entries.entryable_id")
            .where(transactions: { expense_type: nil })
    end

    def recurring_ids
      family.recurring_transactions.where(status: "active", destination_account_id: nil).where("amount > 0").flat_map do |series|
        low, high = amount_range(series)
        scope = spending.where(currency: series.currency).where(amount: low..high)
        name = series.name.to_s.downcase.strip
        conditions = []
        values = []
        if series.merchant_id.present?
          conditions << "transactions.merchant_id = ?"
          values << series.merchant_id
        end
        if name.present?
          conditions << "LOWER(entries.name) = ?"
          values << name
          if name.length >= MIN_PREFIX_LENGTH
            conditions << "(LENGTH(entries.name) >= #{MIN_PREFIX_LENGTH} AND (LOWER(entries.name) LIKE ? OR ? LIKE LOWER(entries.name) || '%'))"
            values << "#{ActiveRecord::Base.sanitize_sql_like(name)}%" << name
          end
        end
        next [] if conditions.empty?

        scope.where(conditions.join(" OR "), *values).pluck(:id)
      end
    end

    def amount_range(series)
      amount = series.amount.to_d.abs
      low = [ series.expected_amount_min, amount ].compact.map { |value| value.to_d.abs }.min * (1 - TOLERANCE)
      high = [ series.expected_amount_max, amount ].compact.map { |value| value.to_d.abs }.max * (1 + TOLERANCE)
      [ low, high ]
    end

    def insurance_ids
      linker = InsuranceLinker.new(family, today: today)
      family.insurances.active.flat_map do |insurance|
        insurance.charges_between(from..today).filter_map do |date, amount, _, _|
          linker.candidates(insurance, date, amount.amount).first&.id
        end
      end
    end
end
