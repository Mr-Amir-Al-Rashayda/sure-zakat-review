class UpgradeZakatAssessments < ActiveRecord::Migration[8.1]
  def change
    # Per-account choices for a user's Zakat report: whether the account is in
    # the report, the user's own share of it and any part of that share that is
    # held for others or is unseparated bank interest. A share grant in Sure is
    # never a claim to the balance, so every answer starts empty.
    create_table :zakat_account_choices, id: :uuid do |t|
      t.references :zakat_assessment, type: :uuid, null: false, foreign_key: { on_delete: :cascade }
      t.references :account, type: :uuid, null: false, foreign_key: { on_delete: :cascade }
      t.boolean :included, null: false, default: true
      t.string :ownership
      t.decimal :share_percent, precision: 7, scale: 4
      t.date :ownership_effective_on
      t.string :restricted_status
      t.decimal :restricted_amount, precision: 19, scale: 4
      t.string :interest_status
      t.decimal :interest_amount, precision: 19, scale: 4
      t.timestamps

      t.index %i[zakat_assessment_id account_id], unique: true, name: "index_zakat_account_choices_on_assessment_and_account"
      t.check_constraint "share_percent IS NULL OR (share_percent >= 0 AND share_percent <= 100)", name: "chk_zakat_account_choices_share_percent"
      t.check_constraint "restricted_amount IS NULL OR restricted_amount >= 0", name: "chk_zakat_account_choices_restricted_amount"
      t.check_constraint "interest_amount IS NULL OR interest_amount >= 0", name: "chk_zakat_account_choices_interest_amount"
    end

    # Debts due and unpaid on the assessment date. A "record" row holds the
    # user's decision about a figure Sure derives from a liability account
    # (exclude it, or correct it); the figure itself is always read live. A
    # "manual" row is a debt the user adds, in its own currency.
    create_table :zakat_debt_items, id: :uuid do |t|
      t.references :zakat_assessment, type: :uuid, null: false, foreign_key: { on_delete: :cascade }
      t.string :kind, null: false
      t.references :account, type: :uuid, foreign_key: { on_delete: :cascade }
      t.date :due_on, null: false
      t.boolean :included, null: false, default: true
      t.string :name
      t.decimal :amount, precision: 19, scale: 4
      t.string :currency
      t.decimal :share_percent, precision: 7, scale: 4, null: false, default: 100
      t.timestamps

      t.index %i[zakat_assessment_id account_id due_on], unique: true, where: "kind = 'record'",
              name: "index_zakat_debt_items_on_record_source"
      t.check_constraint "kind IN ('record', 'manual')", name: "chk_zakat_debt_items_kind"
      t.check_constraint "amount IS NULL OR amount >= 0", name: "chk_zakat_debt_items_amount"
      t.check_constraint "share_percent > 0 AND share_percent <= 100", name: "chk_zakat_debt_items_share_percent"
    end

    # Dated quotes used by Zakat reports, with where and when each came from.
    # Only public rate queries are stored here; nothing about a user.
    create_table :zakat_rate_quotes, id: :uuid do |t|
      t.string :provider, null: false
      t.string :base, null: false
      t.string :quote, null: false
      t.date :requested_on, null: false
      t.date :quoted_on
      t.decimal :rate
      t.string :status, null: false
      t.datetime :retrieved_at, null: false
      t.timestamps

      t.index %i[provider base quote requested_on], unique: true, name: "index_zakat_rate_quotes_on_lookup"
      t.check_constraint "rate IS NULL OR (rate > 0 AND rate <> 'NaN'::numeric)", name: "chk_zakat_rate_quotes_rate_positive"
      t.check_constraint "status IN ('ok', 'unsupported', 'not_found', 'invalid', 'error', 'series')", name: "chk_zakat_rate_quotes_status"
    end

    change_table :zakat_assessments, bulk: true do |t|
      # 1 marks a record saved before this upgrade; it is converted on its
      # next read without changing its original currency or meaning.
      t.integer :inputs_version, null: false, default: 2
      t.date :coverage_confirmed_on
      t.uuid :coverage_confirmed_account_ids, array: true
      t.date :debts_confirmed_on
      t.string :debts_confirmed_fingerprint
      t.integer :hijri_offset_days, null: false, default: 0
      t.string :hawl_start_source
      t.jsonb :hawl_start_evidence
      t.date :hawl_continuity_confirmed_through
      t.string :nisab_override_basis
      t.decimal :nisab_override_amount, precision: 19, scale: 4
      t.decimal :nisab_override_gold_price, precision: 19, scale: 6
      t.date :nisab_override_on
      t.string :nisab_override_source_title
      t.string :nisab_override_source_url
      t.jsonb :rate_overrides, null: false, default: {}
      t.check_constraint "hijri_offset_days BETWEEN -2 AND 2", name: "chk_zakat_assessments_hijri_offset"
      t.check_constraint "nisab_override_amount IS NULL OR nisab_override_amount > 0", name: "chk_zakat_assessments_nisab_override_amount"
      t.check_constraint "nisab_override_gold_price IS NULL OR nisab_override_gold_price > 0", name: "chk_zakat_assessments_nisab_override_gold_price"
    end

    reversible do |dir|
      dir.up do
        execute "UPDATE zakat_assessments SET inputs_version = 1"
        change_column_default :zakat_assessments, :methodology_version, from: "PS-CASH-V1", to: "PS-CASH-V2"
      end
      dir.down do
        change_column_default :zakat_assessments, :methodology_version, from: "PS-CASH-V2", to: "PS-CASH-V1"
      end
    end
  end
end
