# A Zakat payment the user confirms for one Hawl year (the year ending on
# hawl_end_on), in JOD. Kept apart from what the records say was due, so a
# year shows what was due, what was paid and what remains.
class ZakatPayment < ApplicationRecord
  belongs_to :zakat_assessment

  validates :hawl_end_on, :paid_on, presence: true
  validates :amount, numericality: { greater_than: 0 }
  validates :note, length: { maximum: 200 }
  validate :paid_on_not_in_future

  private
    def paid_on_not_in_future
      errors.add(:paid_on, :in_future) if paid_on && paid_on > Date.current
    end
end
