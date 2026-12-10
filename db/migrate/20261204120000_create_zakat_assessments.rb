class CreateZakatAssessments < ActiveRecord::Migration[8.1]
  def change
    # One saved set of PS-CASH-V1 inputs per user. Results are derived on read
    # from Sure's balances; nothing calculated is stored here.
    create_table :zakat_assessments, id: :uuid do |t|
      t.references :user, type: :uuid, null: false, foreign_key: { on_delete: :cascade }, index: { unique: true }
      t.string :methodology_version, null: false, default: "PS-CASH-V1"

      t.date :as_of_date, null: false
      t.string :currency, null: false
      # Ids rather than foreign keys: a deleted or revoked account must surface
      # as "review your selection" instead of vanishing from the saved inputs.
      t.uuid :account_ids, array: true, null: false, default: []

      t.string :ownership_status
      t.string :coverage_status
      t.string :restricted_funds_status
      t.string :interest_status

      t.decimal :nisab_amount, precision: 19, scale: 4
      t.string :nisab_kind
      t.string :nisab_source_title
      t.string :nisab_source_url
      t.date :nisab_source_date
      t.boolean :nisab_applicability_confirmed, null: false, default: false

      t.string :debt_status
      t.decimal :debt_amount, precision: 19, scale: 4

      t.date :hawl_start_date
      t.date :hawl_due_date
      t.string :hawl_start_status
      t.string :hawl_depletion_status
      t.date :hawl_restart_date
      t.date :hawl_restart_due_date

      # The scope (date, accounts, currency) the confirmations above were
      # given for, and the pooled balance on the Hawl start date that the
      # start confirmation rested on. A later change to either asks again.
      t.jsonb :attested_scope, null: false, default: {}
      t.decimal :attested_hawl_start_balance, precision: 19, scale: 4
      t.datetime :attested_at

      t.timestamps
    end

    add_check_constraint :zakat_assessments, "nisab_amount IS NULL OR nisab_amount > 0", name: "zakat_nisab_amount_positive"
    add_check_constraint :zakat_assessments, "debt_amount IS NULL OR debt_amount > 0", name: "zakat_debt_amount_positive"

    # A counter every balance-affecting write bumps in its own transaction,
    # and the value the last successful materialization read under its account
    # lock. Equal means the stored balances cover every write so far.
    add_column :accounts, :balance_inputs_revision, :bigint, null: false, default: 0
    add_column :accounts, :balances_materialized_revision, :bigint, null: false, default: 0
  end
end
