# A debt that was due and unpaid on a Zakat assessment date.
#
# kind "record": the user's decision about a figure Sure reads from one of
# their liability accounts for one due date. The figure itself is read live
# (ZakatAssessment::DebtReader); this row only says to leave it out, or holds
# the amount the user corrected it to. A correction counts as entered by the
# user, not as Sure's record.
#
# kind "manual": a debt the user adds, in its own currency, for a creditor
# Sure does not track.
class ZakatDebtItem < ApplicationRecord
  KINDS = %w[record manual].freeze

  belongs_to :zakat_assessment
  belongs_to :account, optional: true

  normalizes :name, with: ->(value) { value.to_s.strip.presence }
  normalizes :currency, with: ->(value) { value.to_s.strip.upcase.presence }

  validates :kind, inclusion: { in: KINDS }
  validates :due_on, presence: true
  validates :share_percent, numericality: { greater_than: 0, less_than_or_equal_to: 100 }
  validates :amount, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true
  validates :account, presence: true, if: :record?
  validates :name, presence: true, length: { maximum: 120 }, if: :manual?
  validates :amount, presence: true, numericality: { greater_than: 0 }, if: :manual?
  validate :currency_supported, if: :manual?
  validate :due_on_not_after_assessment_date, if: :manual?
  validate :due_on_in_supported_range

  scope :from_records, -> { where(kind: "record") }
  scope :entered_manually, -> { where(kind: "manual") }

  def record? = kind == "record"
  def manual? = kind == "manual"

  def corrected?
    record? && included? && amount.present?
  end

  def share_fraction
    BigDecimal(share_percent.to_s) / 100
  end

  private
    def currency_supported
      Money::Currency.new(currency)
    rescue Money::Currency::UnknownCurrencyError, ArgumentError, NoMethodError
      errors.add(:currency, :invalid)
    end

    def due_on_in_supported_range
      errors.add(:due_on, :out_of_range) if due_on && !ZakatAssessment::SUPPORTED_DATES.cover?(due_on)
    end

    def due_on_not_after_assessment_date
      as_of = zakat_assessment&.as_of_date
      errors.add(:due_on, :after_assessment) if due_on && as_of && due_on > as_of
    end
end
