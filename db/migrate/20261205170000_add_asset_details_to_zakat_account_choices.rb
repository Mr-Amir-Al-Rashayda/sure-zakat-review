# What kind of asset a choice is about, and the facts its Zakat needs: a
# metal's weight, purity and (for silver, or a price the user gives) its
# dated price per gram; a herd's head count; whether jewelry goes beyond what
# is customary. New purposes: land or metal kept as savings, jewelry worn,
# and grazing livestock.
class AddAssetDetailsToZakatAccountChoices < ActiveRecord::Migration[8.1]
  KINDS = %w[home land vehicle trade_inventory gold silver sheep_goats cattle camels other].freeze
  OLD_PURPOSES = %w[personal rental operating trade].freeze
  PURPOSES = %w[personal rental operating trade saving jewelry grazing].freeze

  def change
    change_table :zakat_account_choices, bulk: true do |t|
      t.string :asset_kind
      t.decimal :metal_grams, precision: 12, scale: 3
      t.decimal :metal_purity, precision: 6, scale: 4
      t.decimal :metal_price_per_gram, precision: 19, scale: 6
      t.date :metal_price_on
      t.integer :head_count
      t.boolean :beyond_custom, null: false, default: false
    end

    add_check_constraint :zakat_account_choices, "asset_kind IS NULL OR asset_kind IN (#{KINDS.map { |k| "'#{k}'" }.join(', ')})",
                         name: "chk_zakat_account_choices_asset_kind"
    add_check_constraint :zakat_account_choices, "metal_grams IS NULL OR metal_grams > 0", name: "chk_zakat_account_choices_metal_grams"
    add_check_constraint :zakat_account_choices, "metal_purity IS NULL OR (metal_purity > 0 AND metal_purity <= 1)",
                         name: "chk_zakat_account_choices_metal_purity"
    add_check_constraint :zakat_account_choices, "metal_price_per_gram IS NULL OR metal_price_per_gram > 0",
                         name: "chk_zakat_account_choices_metal_price"
    add_check_constraint :zakat_account_choices, "head_count IS NULL OR head_count > 0", name: "chk_zakat_account_choices_head_count"

    reversible do |direction|
      direction.up { replace_purpose_constraint(PURPOSES) }
      direction.down { replace_purpose_constraint(OLD_PURPOSES) }
    end
  end

  private
    def replace_purpose_constraint(purposes)
      remove_check_constraint :zakat_account_choices, name: "chk_zakat_account_choices_purpose", if_exists: true
      add_check_constraint :zakat_account_choices, "purpose IS NULL OR purpose IN (#{purposes.map { |p| "'#{p}'" }.join(', ')})",
                           name: "chk_zakat_account_choices_purpose"
    end
end
