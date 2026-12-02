class UI::Account::ActivityFeed < ApplicationComponent
  attr_reader :feed_data, :pagy, :search

  def initialize(feed_data:, pagy:, search: nil)
    @feed_data = feed_data
    @pagy = pagy
    @search = search
  end

  def id
    dom_id(account, :activity_feed)
  end

  def broadcast_channel
    account
  end

  def broadcast_refresh!
    Turbo::StreamsChannel.broadcast_replace_to(
      broadcast_channel,
      target: id,
      renderable: self,
      layout: false
    )
  end

  def activity_dates
    feed_data.entries_by_date
  end

  ValuationRun = Data.define(:month, :dates) do
    def latest
      dates.max_by(&:date)
    end
  end

  # Fulas Bank: in an investment account, the days that only update its
  # value come every few days and bury the buys, sales and transfers. Days
  # of a month with nothing but value updates are folded into one line per
  # month that opens to show them. Every other account lists day by day.
  def activity_groups
    return activity_dates unless account.accountable_type.in?(%w[Investment Crypto])

    activity_dates.each_with_object([]) do |data, groups|
      if data.entries.all?(&:valuation?)
        last = groups.last
        if last.is_a?(ValuationRun) && last.month == data.date.beginning_of_month
          last.dates << data
        else
          groups << ValuationRun.new(month: data.date.beginning_of_month, dates: [ data ])
        end
      else
        groups << data
      end
    end
  end

  private
    def account
      feed_data.account
    end
end
