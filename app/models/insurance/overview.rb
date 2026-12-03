# Fulas Bank: the figures of the Seguros page. The policies in force, what
# they cost together, which renew soon, and which vehicles or properties have
# no policy in force tied to them.
class Insurance::Overview
  attr_reader :today

  def initialize(family, assets:, today: Date.current)
    @family = family
    @assets = assets
    @today = today
  end

  def insurances
    @insurances ||= @family.insurances.includes(account: :accountable).with_attached_documents.to_a
  end

  # In force, by kind (the order of Insurance::KINDS) and then by name.
  def active
    @active ||= insurances.select(&:active?).sort_by { |insurance| [ Insurance::KINDS.index(insurance.kind) || Insurance::KINDS.size, insurance.name.downcase ] }
  end

  def inactive
    @inactive ||= insurances.reject(&:active?).sort_by { |insurance| insurance.name.downcase }
  end

  def empty?
    insurances.empty?
  end

  def annual_total
    sum(active.filter_map(&:annual_cost))
  end

  def monthly_total
    sum(active.filter_map(&:monthly_cost))
  end

  # Policies in force whose renewal is within Insurance::RENEWAL_NOTICE,
  # soonest first.
  def renewing_soon
    active.select { |insurance| insurance.renews_soon?(today) }.sort_by { |insurance| insurance.next_renewal(today) }
  end

  # Fulas Bank: the next policy that renews; one that will not be renewed
  # is not renewing, it ends (see #next_ending).
  def next_renewal
    active.select { |insurance| insurance.renewal_date && insurance.ends_on.nil? }.min_by { |insurance| insurance.next_renewal(today) }
  end

  # Fulas Bank: the next policy in force that ends without renewing.
  def next_ending
    active.select(&:ends_on).min_by(&:ends_on)
  end

  # Fulas Bank: the policies of a list grouped as the page shows them:
  # vehicles and home, life and health, then the rest. [[group, [insurances]]].
  GROUPS = {
    "assets" => %w[car motorcycle home],
    "people" => %w[life health accident burial]
  }.freeze

  def grouped(list)
    list.group_by { |insurance| GROUPS.find { |_, kinds| kinds.include?(insurance.kind) }&.first || "other" }
        .sort_by { |group, _| (GROUPS.keys + [ "other" ]).index(group) }
  end

  # Fulas Bank: the pending instalments whose bank charge the app found, to
  # confirm; and the rest, still to come or not yet found.
  def instalments_to_confirm
    pending_instalments.select { |_, instalment| instalment.status(today) == :suggested }
  end

  def instalments_to_come
    pending_instalments.reject { |_, instalment| instalment.status(today) == :suggested }
  end

  # The vehicles and properties with no policy in force tied to them.
  def uninsured_assets
    insured = active.filter_map(&:account_id)
    @assets.reject { |account| insured.include?(account.id) }
  end

  # Fulas Bank: the charges still to come or not yet paid, policy by policy:
  # those of the last UPCOMING_DAYS with no charge found and the ones due in
  # the next UPCOMING_DAYS, soonest first. Each is [insurance, Insurance::Instalment].
  UPCOMING_DAYS = 60

  def pending_instalments
    @pending_instalments ||= active.flat_map do |insurance|
      insurance.recent_instalments(today)
               .reject { |instalment| instalment.status(today) == :paid }
               .select { |instalment| (today - UPCOMING_DAYS..today + UPCOMING_DAYS).cover?(instalment.date) }
               .map { |instalment| [ insurance, instalment ] }
    end.sort_by { |_, instalment| instalment.date }
  end

  # Fulas Bank: what the policies in force will charge in each of the next
  # `count` months, from this one, as [first day of the month, Money].
  def upcoming_months(count = 6)
    start = today.beginning_of_month
    (0...count).map do |offset|
      month = start.advance(months: offset)
      range = month..month.end_of_month
      [ month, sum(active.flat_map { |insurance| insurance.charges_between(range).map(&:second) }) ]
    end
  end

  private
    def sum(amounts)
      return Money.new(0, @family.currency) if amounts.empty?

      amounts.sum(Money.new(0, amounts.first.currency))
    end
end
