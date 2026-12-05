# The user can no longer set their own Nisab threshold or gold price: the
# Nisab always comes from the official publication or the dated gold price.
class RemoveNisabOverrideFromZakatAssessments < ActiveRecord::Migration[8.1]
  def change
    remove_check_constraint :zakat_assessments, "nisab_override_amount IS NULL OR nisab_override_amount > 0",
                            name: "chk_zakat_assessments_nisab_override_amount"
    remove_check_constraint :zakat_assessments, "nisab_override_gold_price IS NULL OR nisab_override_gold_price > 0",
                            name: "chk_zakat_assessments_nisab_override_gold_price"
    remove_column :zakat_assessments, :nisab_override_basis, :string
    remove_column :zakat_assessments, :nisab_override_amount, :decimal, precision: 19, scale: 4
    remove_column :zakat_assessments, :nisab_override_gold_price, :decimal, precision: 19, scale: 6
    remove_column :zakat_assessments, :nisab_override_on, :date
    remove_column :zakat_assessments, :nisab_override_source_title, :string
    remove_column :zakat_assessments, :nisab_override_source_url, :string
  end
end
