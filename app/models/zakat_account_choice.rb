# One account's place in a user's Zakat report: whether it is included, the
# user's share of it (a percentage, which may be typed as an amount in the
# drawer), any bank interest still mixed into that share, and for a property
# or vehicle why it is held. Every answer starts empty; selecting an account
# for the first report declares nothing.
class ZakatAccountChoice < ApplicationRecord
  PURPOSES = %w[personal rental operating trade].freeze

  belongs_to :zakat_assessment
  belongs_to :account

  # Kept for reports saved before the share became a percentage; the
  # percentage decides it now (100% all mine, 0% none, anything else partly).
  enum :ownership, {
    all_mine: "all_mine", partly_mine: "partly_mine", none_mine: "none_mine", not_sure: "not_sure"
  }, validate: { allow_nil: true }
  enum :restricted_status, { none: "none", present: "present", unknown: "unknown" }, prefix: :restricted, validate: { allow_nil: true }
  enum :interest_status, { none: "none", present: "present", unknown: "unknown" }, prefix: :interest, validate: { allow_nil: true }
  enum :purpose, PURPOSES.index_by(&:itself), prefix: :purpose, validate: { allow_nil: true }

  before_validation :derive_ownership_from_share
  before_validation :clear_inapplicable_values

  validates :account_id, uniqueness: { scope: :zakat_assessment_id }
  validates :share_percent, numericality: { greater_than_or_equal_to: 0, less_than_or_equal_to: 100 }, allow_nil: true
  validates :interest_amount, numericality: { greater_than: 0 }, allow_nil: true
  validate :share_has_at_most_four_decimals

  # Saved from the Account details drawer: the share and the interest
  # question are both answered, so the account is complete once saved.
  validate :share_answered, on: %i[cash_details asset_details], unless: -> { purpose.present? && !purpose_trade? }
  validates :interest_status, inclusion: { in: %w[none present] }, on: :cash_details, if: -> { share_fraction&.positive? }
  validates :interest_amount, presence: true, on: :cash_details, if: :interest_present?
  validates :purpose, presence: true, on: :asset_details

  # The user's fraction of the balance, or nil while it is not known.
  def share_fraction
    return BigDecimal(share_percent.to_s) / 100 if share_percent.present?

    case ownership
    when "all_mine" then BigDecimal("1")
    when "none_mine" then BigDecimal("0")
    end
  end

  # An answer recorded from a date applies to that date and later ones only.
  def ownership_applies_on?(date)
    ownership_effective_on.nil? || ownership_effective_on <= date
  end

  def counted_purpose?
    purpose_trade?
  end

  private
    def derive_ownership_from_share
      return if share_percent.blank?

      percent = BigDecimal(share_percent.to_s)
      self.ownership = if percent >= 100 then "all_mine"
      elsif percent.zero? then "none_mine"
      else "partly_mine"
      end
    rescue ArgumentError, TypeError
      nil
    end

    def clear_inapplicable_values
      self.interest_amount = nil unless interest_present?
    end

    def share_answered
      errors.add(:share_percent, :blank) if share_fraction.nil?
    end

    # The column keeps four decimals and would round anything finer, so the
    # typed value is checked before that happens.
    def share_has_at_most_four_decimals
      raw = share_percent_before_type_cast.to_s.strip
      errors.add(:share_percent, :too_precise) if raw.match?(/\.\d{5,}\z/)
    end
end
