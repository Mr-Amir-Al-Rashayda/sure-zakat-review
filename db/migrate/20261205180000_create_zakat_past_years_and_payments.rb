# Past Hawl years: payments the user confirms for a year, and the user's own
# estimate for a year the records in Sure don't cover (when Nisab was
# reached and how much was held), kept apart and always labelled.
class CreateZakatPastYearsAndPayments < ActiveRecord::Migration[8.1]
  def change
    create_table :zakat_payments, id: :uuid do |t|
      t.references :zakat_assessment, null: false, foreign_key: { on_delete: :cascade }, type: :uuid
      t.date :hawl_end_on, null: false
      t.decimal :amount, precision: 19, scale: 3, null: false
      t.date :paid_on, null: false
      t.string :note
      t.timestamps
      t.check_constraint "amount > 0", name: "chk_zakat_payments_amount"
      t.index %i[zakat_assessment_id hawl_end_on]
    end

    create_table :zakat_past_years, id: :uuid do |t|
      t.references :zakat_assessment, null: false, foreign_key: { on_delete: :cascade }, type: :uuid
      t.date :hawl_end_on, null: false
      t.decimal :wealth, precision: 19, scale: 3, null: false
      t.decimal :debts, precision: 19, scale: 3, null: false, default: 0
      t.decimal :nisab, precision: 19, scale: 3
      t.string :basis, null: false
      t.timestamps
      t.check_constraint "wealth >= 0 AND debts >= 0", name: "chk_zakat_past_years_amounts"
      t.check_constraint "nisab IS NULL OR nisab > 0", name: "chk_zakat_past_years_nisab"
      t.index %i[zakat_assessment_id hawl_end_on], unique: true
    end
  end
end
