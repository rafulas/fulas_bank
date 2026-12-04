require "test_helper"

class TransactionImportTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper, ImportInterfaceTest

  setup do
    @subject = @import = imports(:transaction)
  end

  test "uploaded? if raw_file_str is present" do
    @import.expects(:raw_file_str).returns("test").once
    assert @import.uploaded?
  end

  test "configured? if uploaded and rows are generated" do
    @import.expects(:uploaded?).returns(true).once
    @import.expects(:rows_count).returns(1).once
    assert @import.configured?
  end

  test "cleaned? if rows are generated and valid" do
    @import.expects(:configured?).returns(true).once
    assert @import.cleaned?
  end

  test "publishable? if cleaned and mappings are valid" do
    @import.expects(:cleaned?).returns(true).once
    assert @import.publishable?
  end

  test "imports transactions, categories, tags, and accounts" do
    import = <<~CSV
      date,name,amount,category,tags,account,notes
      01/01/2024,Txn1,100,TestCategory1,TestTag1,TestAccount1,notes1
      01/02/2024,Txn2,200,TestCategory2,TestTag1|TestTag2,TestAccount2,notes2
      01/03/2024,Txn3,300,,,,notes3
    CSV

    @import.update!(
      raw_file_str: import,
      date_col_label: "date",
      amount_col_label: "amount",
      date_format: "%m/%d/%Y"
    )

    @import.generate_rows_from_csv

    @import.mappings.create! key: "TestCategory1", create_when_empty: true, type: "Import::CategoryMapping"
    @import.mappings.create! key: "TestCategory2", mappable: categories(:food_and_drink), type: "Import::CategoryMapping"
    @import.mappings.create! key: "", create_when_empty: false, mappable: nil, type: "Import::CategoryMapping" # Leaves uncategorized

    @import.mappings.create! key: "TestTag1", create_when_empty: true, type: "Import::TagMapping"
    @import.mappings.create! key: "TestTag2", mappable: tags(:one), type: "Import::TagMapping"
    @import.mappings.create! key: "", create_when_empty: false, mappable: nil, type: "Import::TagMapping" # Leaves untagged

    @import.mappings.create! key: "TestAccount1", create_when_empty: true, type: "Import::AccountMapping"
    @import.mappings.create! key: "TestAccount2", mappable: accounts(:depository), type: "Import::AccountMapping"
    @import.mappings.create! key: "", mappable: accounts(:depository), type: "Import::AccountMapping"

    @import.reload

    assert_difference -> { Entry.count } => 3,
                      -> { Transaction.count } => 3,
                      -> { Tag.count } => 1,
                      -> { Category.count } => 1,
                      -> { Account.count } => 1 do
      @import.publish
    end

    assert_equal "complete", @import.status
  end

  test "imports the merchant column, reusing a merchant with the same name" do
    lidl = @import.family.merchants.create!(name: "Lidl")
    csv = <<~CSV
      date,name,amount,merchant
      01/01/2024,Compra 1,10,LIDL
      01/02/2024,Compra 2,20,Mercadona
      01/03/2024,Compra 3,30,mercadona
      01/04/2024,Compra 4,40,
    CSV

    @import.update!(
      raw_file_str: csv,
      date_col_label: "date",
      amount_col_label: "amount",
      name_col_label: "name",
      merchant_col_label: "merchant",
      date_format: "%m/%d/%Y",
      account: accounts(:depository)
    )
    @import.generate_rows_from_csv
    @import.mappings.create! key: "", create_when_empty: false, mappable: nil, type: "Import::CategoryMapping"
    @import.mappings.create! key: "", create_when_empty: false, mappable: nil, type: "Import::TagMapping"
    @import.reload

    assert_difference -> { @import.family.merchants.count } => 1 do
      @import.publish
    end

    merchants = @import.entries.order(:date).map { |entry| entry.transaction.merchant&.name }
    assert_equal [ "Lidl", "Mercadona", "Mercadona", nil ], merchants
    assert_equal lidl, @import.entries.find_by(name: "Compra 1").transaction.merchant
  end

  test "leaves out rows dated after today and counts them" do
    travel_to Date.new(2026, 10, 16) do
      csv = <<~CSV
        date,name,amount
        10/15/2026,Ayer,10
        10/16/2026,Hoy,20
        10/19/2026,Nómina,-1500
        10/20/2026,Hipoteca,1200
      CSV

      @import.update!(raw_file_str: csv, date_col_label: "date", amount_col_label: "amount",
                      name_col_label: "name", date_format: "%m/%d/%Y", account: accounts(:depository))
      @import.generate_rows_from_csv
      @import.reload

      assert_equal [ "Ayer", "Hoy" ], @import.rows.ordered.map(&:name)
      assert_equal 2, @import.rows_count
      assert_equal 2, @import.skipped_future_rows_count
      assert @import.rows.all?(&:valid?)
    end
  end

  test "imports transactions with separate type column for signage convention" do
    import = <<~CSV
      date,amount,amount_type
      01/01/2024,100,debit
      01/02/2024,200,credit
      01/03/2024,300,debit
    CSV

    @import.update!(
      account: accounts(:depository),
      raw_file_str: import,
      date_col_label: "date",
      date_format: "%m/%d/%Y",
      amount_col_label: "amount",
      entity_type_col_label: "amount_type",
      amount_type_identifier_value: "debit",
      amount_type_inflow_value: "inflows_positive",
      amount_type_strategy: "custom_column",
      signage_convention: nil # Explicitly set to nil to prove this is not needed
    )

    @import.generate_rows_from_csv

    @import.reload

    assert_difference -> { Entry.count } => 3,
                      -> { Transaction.count } => 3 do
      @import.publish
    end

    assert_equal [ -100, 200, -300 ], @import.entries.order(:date).map(&:amount)
  end

  test "csv_template uses ISO dates" do
    first_row = @import.csv_template.first

    assert_equal "2024-05-15", first_row["date*"]
  end

  test "generates rows from legacy account_name header with template labels" do
    import_csv = <<~CSV
      date,account_name,amount,name
      2024-05-15,Checking Account,42.50,Legacy Export Row
    CSV

    @import.update!(
      raw_file_str: import_csv,
      date_col_label: "date*",
      amount_col_label: "amount*",
      name_col_label: "name",
      account_col_label: "account",
      date_format: "%Y-%m-%d",
      amount_type_strategy: "signed_amount",
      signage_convention: "inflows_negative"
    )

    @import.generate_rows_from_csv
    row = @import.rows.reload.first

    assert row.valid?
    assert_equal "Checking Account", row.account
    assert_equal "2024-05-15", row.date
    assert_equal BigDecimal("42.50"), row.signed_amount
  end

  test "generates rows from alias column when configured column value is blank" do
    import_csv = <<~CSV
      date*,account,account_name,amount,name
      2024-05-15,,Checking Account,42.50,Legacy Export Row
    CSV

    @import.update!(
      raw_file_str: import_csv,
      date_col_label: "date*",
      amount_col_label: "amount*",
      name_col_label: "name",
      account_col_label: "account",
      date_format: "%Y-%m-%d",
      amount_type_strategy: "signed_amount",
      signage_convention: "inflows_negative"
    )

    @import.generate_rows_from_csv
    row = @import.rows.reload.first

    assert row.valid?
    assert_equal "Checking Account", row.account
  end

  test "rejects duplicate normalized CSV headers" do
    import_csv = <<~CSV
      date,date*,amount,name
      2024-05-15,2024-05-16,42.50,Duplicate Date Row
    CSV

    @import.update!(
      raw_file_str: import_csv,
      date_col_label: "date",
      amount_col_label: "amount",
      name_col_label: "name",
      date_format: "%Y-%m-%d",
      amount_type_strategy: "signed_amount",
      signage_convention: "inflows_negative"
    )

    error = assert_raises(ActiveRecord::RecordInvalid) { @import.generate_rows_from_csv }

    assert_includes error.record.errors.full_messages.to_sentence, "date, date*"
  end

  test "parses legacy comma tags and escaped pipe tags" do
    assert_equal [ "groceries", "essentials" ], Import::Row.new(tags: "groceries,essentials").tags_list
    assert_equal [ "Food, Dining", "essentials" ], Import::Row.new(tags: "Food\\, Dining,essentials").tags_list
    assert_equal [ "Food|Dining" ], Import::Row.new(tags: "Food\\|Dining").tags_list
    assert_equal [ "Food|Dining", "essentials" ], Import::Row.new(tags: "Food\\|Dining|essentials").tags_list
  end

  test "parses semicolon tags, trimming spaces and dropping blanks and repeats" do
    assert_equal [ "Cupra", "Verano 2026", "Viaje La Manga" ],
      Import::Row.new(tags: "Cupra;Verano 2026; Viaje La Manga").tags_list
    assert_equal [ "Viaje Roma, Italia", "Verano" ], Import::Row.new(tags: "Viaje Roma, Italia;Verano").tags_list
    assert_equal [ "A;B", "C" ], Import::Row.new(tags: "A\\;B,C").tags_list
    assert_equal [ "Boda", "Viajes" ], Import::Row.new(tags: "Boda; ;Viajes;Boda;").tags_list
    assert_equal [ "" ], Import::Row.new(tags: " ; ").tags_list
  end

  test "maps each semicolon-separated tag as its own tag" do
    csv = <<~CSV
      date,amount,name,tags
      01/01/2024,-10,Gasolinera,Cupra;Verano 2026; Viaje La Manga
      01/02/2024,-20,Hotel,"Verano 2026;Viaje La Manga"
    CSV

    @import.update!(raw_file_str: csv, date_col_label: "date", amount_col_label: "amount", name_col_label: "name", tags_col_label: "tags", date_format: "%m/%d/%Y")
    @import.generate_rows_from_csv

    assert_equal [ "Cupra", "Verano 2026", "Viaje La Manga" ],
      Import::TagMapping.mappables_by_key(@import.reload).keys.sort
  end

  test "does not create duplicate when matching transaction exists with same name" do
    account = accounts(:depository)

    # Create an existing manual transaction
    existing_entry = account.entries.create!(
      date: Date.new(2024, 1, 1),
      amount: 100,
      currency: "USD",
      name: "Coffee Shop",
      entryable: Transaction.new(category: categories(:food_and_drink))
    )

    # Try to import a CSV with the same transaction
    import_csv = <<~CSV
      date,name,amount
      01/01/2024,Coffee Shop,100
    CSV

    @import.update!(
      account: account,
      raw_file_str: import_csv,
      date_col_label: "date",
      amount_col_label: "amount",
      name_col_label: "name",
      date_format: "%m/%d/%Y",
      amount_type_strategy: "signed_amount",
      signage_convention: "inflows_negative"
    )

    @import.generate_rows_from_csv
    @import.reload

    # Should not create a new entry, should update the existing one
    assert_no_difference -> { Entry.count } do
      assert_no_difference -> { Transaction.count } do
        @import.publish
      end
    end

    # The existing entry should now be linked to the import
    assert_equal @import.id, existing_entry.reload.import_id
  end

  test "Fulas Bank: importing a statement again keeps what was set by hand and says what was already there" do
    account = accounts(:depository)
    existing_entry = account.entries.create!(
      date: Date.new(2024, 1, 1), amount: 100, currency: "USD", name: "Coffee Shop", notes: "Con Ana",
      entryable: Transaction.new(category: categories(:food_and_drink))
    )

    @import.update!(
      account: account,
      raw_file_str: "date,name,amount,category,notes\n01/01/2024,Coffee Shop,100,Otra,Del banco\n02/01/2024,Bakery,20,,\n",
      date_col_label: "date", amount_col_label: "amount", name_col_label: "name",
      category_col_label: "category", notes_col_label: "notes",
      date_format: "%m/%d/%Y", amount_type_strategy: "signed_amount", signage_convention: "inflows_negative"
    )
    @import.generate_rows_from_csv
    @import.mappings.create! key: "Otra", mappable: categories(:income), type: "Import::CategoryMapping"
    @import.mappings.create! key: "", create_when_empty: false, mappable: nil, type: "Import::CategoryMapping"
    @import.reload

    assert_equal 1, @import.existing_rows_count
    assert_equal 1, @import.dry_run[:transactions]

    @import.publish
    @import.reload

    assert_equal categories(:food_and_drink), existing_entry.reload.transaction.category
    assert_equal "Con Ana", existing_entry.notes
    assert_equal({ "created" => 1, "existing" => 1 }, @import.published_counts)
  end

  test "creates new transaction when name differs even if date and amount match" do
    account = accounts(:depository)

    # Create an existing manual transaction
    existing_entry = account.entries.create!(
      date: Date.new(2024, 1, 1),
      amount: 100,
      currency: "USD",
      name: "Coffee Shop",
      entryable: Transaction.new
    )

    # Try to import a CSV with same date/amount but different name
    import_csv = <<~CSV
      date,name,amount
      01/01/2024,Different Store,100
    CSV

    @import.update!(
      account: account,
      raw_file_str: import_csv,
      date_col_label: "date",
      amount_col_label: "amount",
      name_col_label: "name",
      date_format: "%m/%d/%Y",
      amount_type_strategy: "signed_amount",
      signage_convention: "inflows_negative"
    )

    @import.generate_rows_from_csv
    @import.reload
    # Fulas Bank: it looks like the one entered by hand; the user says they
    # are different.
    assert_equal [ existing_entry ], @import.possible_duplicates.map(&:entry)
    @import.rows.first.update!(duplicate_choice: "import")
    @import.reload

    # Should create a new entry because the name is different
    assert_difference -> { Entry.count } => 1,
                      -> { Transaction.count } => 1 do
      @import.publish
    end

    # Both transactions should exist
    assert_equal 2, account.entries.where(date: Date.new(2024, 1, 1), amount: 100).count
  end

  test "Fulas Bank: a movement entered by hand with another name is not duplicated, and either name can stay" do
    account = accounts(:depository)
    mine = account.entries.create!(date: Date.new(2024, 1, 17), amount: 30, currency: "USD", name: "Cena La Tasca",
                                   entryable: Transaction.new(category: categories(:food_and_drink)))
    theirs = account.entries.create!(date: Date.new(2024, 1, 20), amount: 12, currency: "USD", name: "Café",
                                     entryable: Transaction.new)

    @import.update!(
      account: account,
      raw_file_str: "date,name,amount\n01/18/2024,RESTAURANTE LA TASCA CENTRO,30\n01/20/2024,CAFETERIA REAL,12\n01/25/2024,Otra cosa,30\n",
      date_col_label: "date", amount_col_label: "amount", name_col_label: "name",
      date_format: "%m/%d/%Y", amount_type_strategy: "signed_amount", signage_convention: "inflows_negative"
    )
    @import.generate_rows_from_csv
    @import.reload

    possible = @import.possible_duplicates
    assert_equal [ mine, theirs ], possible.map(&:entry), "a day apart at most; the one five days later is new"
    assert_equal 1, @import.dry_run[:transactions]

    # Keep my name for the dinner (the default), take the bank's for the coffee.
    @import.rows.find_by(name: "CAFETERIA REAL").update!(duplicate_choice: "file")
    @import.reload

    assert_difference -> { Entry.count } => 1 do
      @import.publish
    end

    assert_equal "Cena La Tasca", mine.reload.name
    assert_equal categories(:food_and_drink), mine.transaction.category
    assert_equal "CAFETERIA REAL", theirs.reload.name
    assert_equal @import.id, mine.import_id
    assert_not mine.unseen?, "it was already there: no new dot"
  end

  # Fulas Bank: the bank's «Traspaso programa Tu Cuenta» and Bilance's
  # «Redondeo tarjeta» are one transfer, named twice.
  test "keeps a transfer once when it comes again under another name" do
    account = accounts(:depository)
    traspasos = account.family.categories.find_by(special: "transfers") ||
      account.family.categories.create!(name: "Traspasos", special: "transfers", color: "#7c7ca0")
    account.entries.create!(
      date: Date.new(2024, 1, 1), amount: 21, currency: "USD", name: "Redondeo tarjeta",
      entryable: Transaction.new(category: traspasos)
    )

    @import.update!(
      account: account,
      raw_file_str: "date,name,amount,category,notes\n01/01/2024,Traspaso programa Tu Cuenta,21,#{traspasos.name},TRASPASO PROGRAMA\n01/01/2024,Bar,21,,\n",
      date_col_label: "date", amount_col_label: "amount", name_col_label: "name", category_col_label: "category", notes_col_label: "notes",
      date_format: "%m/%d/%Y", amount_type_strategy: "signed_amount", signage_convention: "inflows_negative"
    )
    @import.generate_rows_from_csv
    @import.mappings.create! key: traspasos.name, mappable: traspasos, type: "Import::CategoryMapping"
    @import.mappings.create! key: "", create_when_empty: false, mappable: nil, type: "Import::CategoryMapping"
    @import.reload

    # The bar is a different movement; the transfer is not imported again.
    assert_difference -> { account.entries.count } => 1 do
      @import.publish
    end
    assert_equal %w[Bar Redondeo\ tarjeta], account.entries.where(date: Date.new(2024, 1, 1)).order(:name).pluck(:name)
    assert_equal "TRASPASO PROGRAMA", account.entries.find_by!(name: "Redondeo tarjeta").notes
  end

  test "imports all identical transactions from CSV even when one exists in database" do
    account = accounts(:depository)

    # Create an existing manual transaction
    existing_entry = account.entries.create!(
      date: Date.new(2024, 1, 1),
      amount: 50,
      currency: "USD",
      name: "Vending Machine",
      entryable: Transaction.new
    )

    # Import CSV with 3 identical transactions (e.g., buying from vending machine 3 times)
    import_csv = <<~CSV
      date,name,amount
      01/01/2024,Vending Machine,50
      01/01/2024,Vending Machine,50
      01/01/2024,Vending Machine,50
    CSV

    @import.update!(
      account: account,
      raw_file_str: import_csv,
      date_col_label: "date",
      amount_col_label: "amount",
      name_col_label: "name",
      date_format: "%m/%d/%Y",
      amount_type_strategy: "signed_amount",
      signage_convention: "inflows_negative"
    )

    @import.generate_rows_from_csv
    @import.reload

    # Should update 1 existing and create 2 new (total of 3 in system)
    # The first matching row claims the existing entry, the other 2 create new ones
    assert_difference -> { Entry.count } => 2,
                      -> { Transaction.count } => 2 do
      @import.publish
    end

    # Should have exactly 3 identical transactions total
    assert_equal 3, account.entries.where(
      date: Date.new(2024, 1, 1),
      amount: 50,
      name: "Vending Machine"
    ).count

    # The existing entry should be linked to the import
    assert_equal @import.id, existing_entry.reload.import_id
  end

  test "imports all identical transactions from CSV when none exist in database" do
    account = accounts(:depository)

    # Import CSV with 3 identical transactions (no existing entry in database)
    import_csv = <<~CSV
      date,name,amount
      01/01/2024,Vending Machine,50
      01/01/2024,Vending Machine,50
      01/01/2024,Vending Machine,50
    CSV

    @import.update!(
      account: account,
      raw_file_str: import_csv,
      date_col_label: "date",
      amount_col_label: "amount",
      name_col_label: "name",
      date_format: "%m/%d/%Y",
      amount_type_strategy: "signed_amount",
      signage_convention: "inflows_negative"
    )

    @import.generate_rows_from_csv
    @import.reload

    # Should create all 3 as new transactions
    assert_difference -> { Entry.count } => 3,
                      -> { Transaction.count } => 3 do
      @import.publish
    end

    # Should have exactly 3 identical transactions
    assert_equal 3, account.entries.where(
      date: Date.new(2024, 1, 1),
      amount: 50,
      name: "Vending Machine"
    ).count
  end

  test "uses family currency as fallback when account has no currency and no CSV currency column" do
    account = accounts(:depository)
    family = account.family

    # Clear the account's currency to simulate an account without currency set
    account.update_column(:currency, nil)

    import_csv = <<~CSV
      date,name,amount
      01/01/2024,Test Transaction,100
    CSV

    @import.update!(
      account: account,
      raw_file_str: import_csv,
      date_col_label: "date",
      amount_col_label: "amount",
      name_col_label: "name",
      date_format: "%m/%d/%Y",
      amount_type_strategy: "signed_amount",
      signage_convention: "inflows_negative"
    )

    @import.generate_rows_from_csv
    @import.reload

    assert_difference -> { Entry.count } => 1 do
      @import.publish
    end

    # The transaction should have the family's currency as fallback
    entry = @import.entries.first
    assert_equal family.currency, entry.currency
  end

  test "does not raise error when all accounts are properly mapped" do
    # Import CSV with multiple accounts, all mapped
    import_csv = <<~CSV
      date,name,amount,account
      01/01/2024,Coffee Shop,100,Checking Account
      01/02/2024,Grocery Store,200,Credit Card
    CSV

    checking = accounts(:depository)
    credit_card = accounts(:credit_card)

    @import.update!(
      account: nil,
      raw_file_str: import_csv,
      date_col_label: "date",
      amount_col_label: "amount",
      name_col_label: "name",
      account_col_label: "account",
      date_format: "%m/%d/%Y",
      amount_type_strategy: "signed_amount",
      signage_convention: "inflows_negative"
    )

    @import.generate_rows_from_csv

    # Map both accounts
    @import.mappings.create!(key: "Checking Account", mappable: checking, type: "Import::AccountMapping")
    @import.mappings.create!(key: "Credit Card", mappable: credit_card, type: "Import::AccountMapping")
    @import.mappings.create!(key: "", mappable: nil, create_when_empty: false, type: "Import::CategoryMapping")
    @import.mappings.create!(key: "", mappable: nil, create_when_empty: false, type: "Import::TagMapping")

    @import.reload

    # Should succeed without errors
    assert_difference -> { Entry.count } => 2,
                      -> { Transaction.count } => 2 do
      @import.publish
    end

    assert_equal "complete", @import.status

    # Check that each account got one entry from this import
    assert_equal 1, checking.entries.where(import: @import).count
    assert_equal 1, credit_card.entries.where(import: @import).count
  end

  test "skips specified number of rows" do
    account = accounts(:depository)
    import_csv = <<~CSV
      Some Metadata provided by bank
      Generated on 2024-01-01
      date,name,amount
      01/01/2024,Transaction 1,100
      01/02/2024,Transaction 2,200
    CSV

    @import.update!(
      account: account,
      raw_file_str: import_csv,
      date_col_label: "date",
      amount_col_label: "amount",
      name_col_label: "name",
      date_format: "%m/%d/%Y",
      amount_type_strategy: "signed_amount",
      signage_convention: "inflows_negative",
      rows_to_skip: 2
    )

    @import.generate_rows_from_csv
    @import.reload

    # helper to check rows - assuming 2 valid rows
    assert_equal 2, @import.rows.count

    # Sort to ensure order
    rows = @import.rows.order(date: :asc)

    assert_equal "Transaction 1", rows.first.name
    assert_equal "100", rows.first.amount
  end
end
