# Fulas Bank: «Actualizar saldo» no longer writes «Ajuste de saldo» movements
# (card statements counted them as spending). The ones there are become part
# of each account's starting balance; today's balances stay the same.
class FoldBalanceAdjustmentsIntoStartingBalance < ActiveRecord::Migration[8.1]
  def up
    result = Account::AdjustmentsToStartingBalance.run

    say "Ajustes de saldo integrados en el saldo de partida: #{result.converted.size} cuenta(s)"
    result.skipped.each do |account|
      say "Sin cambios (el saldo no cuadraba): #{account.name} (#{account.id})"
    end

    result.converted.each do |account|
      account.sync_later
    rescue StandardError => e
      say "No se ha podido recalcular #{account.name}: #{e.message}"
    end
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
