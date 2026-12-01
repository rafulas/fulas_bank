# Fulas Bank: Inicio's overdraft warning (see OverdraftWarning). It loads in
# its own frame: it runs the forecast, which would hold the whole page back.
class OverdraftWarningsController < ApplicationController
  def show
    @warning = OverdraftWarning.new(Current.family, user: Current.user)
    render layout: false
  end
end
