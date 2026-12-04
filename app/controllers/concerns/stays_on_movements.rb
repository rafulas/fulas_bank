# Fulas Bank: a charge linked from its movement (to a car, a home or a policy)
# leaves the user on the list they were on: the dialog and the movement's
# detail close and the notice shows, without loading the page again, so the
# filters, the scroll and the blocks already loaded stay as they were.
module StaysOnMovements
  extend ActiveSupport::Concern

  private
    def from_movement?
      params[:from] == "movement"
    end

    def respond_on_movements(notice: nil, alert: nil)
      respond_to do |format|
        format.turbo_stream do
          flash.now[:notice] = notice if notice
          flash.now[:alert] = alert if alert
          render turbo_stream: [
            turbo_stream.update("modal", ""),
            turbo_stream.update("drawer", ""),
            *flash_notification_stream_items
          ]
        end
        format.any { redirect_back_or_to transactions_path, notice: notice, alert: alert }
      end
    end
end
