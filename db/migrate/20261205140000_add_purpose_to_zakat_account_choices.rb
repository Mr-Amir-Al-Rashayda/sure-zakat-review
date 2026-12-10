class AddPurposeToZakatAccountChoices < ActiveRecord::Migration[8.1]
  def change
    # Why the user holds a property or vehicle: only one held for sale
    # (trade) counts toward Zakat; personal, rental and operating assets are
    # excluded (rules R05, R06).
    add_column :zakat_account_choices, :purpose, :string
    add_check_constraint :zakat_account_choices, "purpose IS NULL OR purpose IN ('personal', 'rental', 'operating', 'trade')",
                         name: "chk_zakat_account_choices_purpose"
  end
end
