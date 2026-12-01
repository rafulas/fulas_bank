# All accounts are "anchored" with start/end valuation records, with transactions,
# trades, and reconciliations between them.
module Account::Anchorable
  extend ActiveSupport::Concern

  included do
    include Monetizable

    monetize :opening_balance
  end

  # Fulas Bank: the managers remember the opening balance they read; forget
  # them once it has changed underneath (Account::BalanceAdjuster).
  def reset_balance_managers
    @opening_balance_manager = nil
    @current_balance_manager = nil
  end

  def reload(...)
    reset_balance_managers
    super
  end

  def set_opening_anchor_balance(**opts)
    result = opening_balance_manager.set_opening_balance(**opts)
    sync_later if result.success?
    result
  end

  # Fulas Bank: the day the account starts counting in net worth, keeping
  # its opening value (a house added today that was bought years ago).
  # True when there was nothing to move or it moved.
  def move_opening_anchor_date(date)
    return true if date.nil? || linked? || date == opening_anchor_date

    set_opening_anchor_balance(balance: opening_anchor_balance, date: date).success?
  end

  # Fulas Bank: the day a new account's typed balance is for, by default.
  # Current accounts and cards: the close of yesterday, which is what a
  # statement shows (the «Disponible» after yesterday's last movement).
  # Everything dated today or later then adds on top, and earlier movements
  # are worked out backwards from it (Balance::ForwardCalculator). With today
  # as the default, anything recorded later the same day was absorbed by the
  # typed balance and never moved it. Other accounts keep today: their
  # balance is a value (a house, a car), not a running sum of movements.
  def default_opening_balance_date
    balance_type == :cash ? Time.zone.yesterday : Time.zone.today
  end

  def opening_anchor_date
    opening_balance_manager.opening_date
  end

  def opening_anchor_balance
    opening_balance_manager.opening_balance
  end

  def has_opening_anchor?
    opening_balance_manager.has_opening_anchor?
  end

  def history_start_date
    if linked? && balance_type == :investment
      Balance::LinkedInvestmentSeriesNormalizer.supported_history_start_date(self)
    else
      [
        (opening_anchor_date if has_opening_anchor?),
        entries.excluding_pending.minimum(:date),
        balances.minimum(:date)
      ].compact.min
    end
  end

  # `date` is the day the balance describes, for a provider whose figures are
  # as of a statement rather than of this moment; it defaults to today.
  # Pass schedule_sync: false when the caller schedules the account sync
  # itself, such as a provider sync that syncs its accounts afterwards.
  def set_current_balance(balance, date: nil, schedule_sync: true)
    result = current_balance_manager.set_current_balance(balance, date: date)
    sync_later if schedule_sync && result.success?
    result
  end

  def current_anchor_balance
    current_balance_manager.current_balance
  end

  def current_anchor_date
    current_balance_manager.current_date
  end

  def has_current_anchor?
    current_balance_manager.has_current_anchor?
  end

  private
    def opening_balance_manager
      @opening_balance_manager ||= Account::OpeningBalanceManager.new(self)
    end

    def current_balance_manager
      @current_balance_manager ||= Account::CurrentBalanceManager.new(self)
    end
end
