# One account's place in a user's Zakat report: whether it is included, how
# much of it is the user's, and any part of that share that is held for others
# (restricted) or is bank interest still mixed into the balance. Every answer
# starts empty; selecting an account for the first report declares nothing.
class ZakatAccountChoice < ApplicationRecord
  belongs_to :zakat_assessment
  belongs_to :account

  enum :ownership, {
    all_mine: "all_mine", partly_mine: "partly_mine", none_mine: "none_mine", not_sure: "not_sure"
  }, validate: { allow_nil: true }
  enum :restricted_status, { none: "none", present: "present", unknown: "unknown" }, prefix: :restricted, validate: { allow_nil: true }
  enum :interest_status, { none: "none", present: "present", unknown: "unknown" }, prefix: :interest, validate: { allow_nil: true }

  before_validation :clear_inapplicable_values

  validates :account_id, uniqueness: { scope: :zakat_assessment_id }
  validates :share_percent, presence: true, numericality: { greater_than_or_equal_to: 0, less_than_or_equal_to: 100 }, if: :partly_mine?
  validates :restricted_amount, numericality: { greater_than: 0 }, allow_nil: true
  validates :interest_amount, numericality: { greater_than: 0 }, allow_nil: true
  validate :share_has_at_most_four_decimals

  # The user's fraction of the balance, or nil while it is not known. "Not
  # sure" never becomes 0% or 100%.
  def share_fraction
    case ownership
    when "all_mine" then BigDecimal("1")
    when "none_mine" then BigDecimal("0")
    when "partly_mine" then share_percent && BigDecimal(share_percent.to_s) / 100
    end
  end

  # An answer recorded from a date applies to that date and later ones only.
  def ownership_applies_on?(date)
    ownership_effective_on.nil? || ownership_effective_on <= date
  end

  def ownership_answered?
    ownership.present? && !not_sure?
  end

  private
    def clear_inapplicable_values
      self.share_percent = nil unless partly_mine?
      self.restricted_amount = nil unless restricted_present?
      self.interest_amount = nil unless interest_present?
    end

    # The column keeps four decimals and would round anything finer, so the
    # typed value is checked before that happens.
    def share_has_at_most_four_decimals
      raw = share_percent_before_type_cast.to_s.strip
      errors.add(:share_percent, :too_precise) if raw.match?(/\.\d{5,}\z/)
    end
end
