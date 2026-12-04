# A cached answer from a rate provider for one pair on one requested date:
# "1 base = rate quote", the date the provider's quote is actually from, and
# when it was retrieved. A provider error or an unsupported pair is cached too,
# briefly, so a report never waits on the same failing request twice.
#
# Rows hold public market data only, never anything about a user.
class ZakatRateQuote < ApplicationRecord
  # "series" marks a fetched date range (ZakatAssessment::Rates.mark_series_fetched).
  STATUSES = %w[ok unsupported not_found invalid error series].freeze

  validates :provider, :base, :quote, :requested_on, :retrieved_at, presence: true
  validates :status, inclusion: { in: STATUSES }
  validates :rate, presence: true, if: :ok?
  validate :rate_usable, if: :ok?
  validate :quoted_on_not_after_requested_on, if: :ok?

  scope :for_pair, ->(base, quote) { where(base: base, quote: quote) }

  def ok? = status == "ok"

  # Whether to ask the provider again. A quote dated on the requested day is
  # final. One from an earlier day is final once the requested day is a few
  # days behind the retrieval, since a later publication can no longer be
  # missing; until then it is re-checked at most hourly. Failures are retried
  # after a few minutes, an unsupported pair after a day.
  def refresh_due?(now: Time.current)
    case status
    when "ok"
      return false if quoted_on == requested_on
      return false if retrieved_at.to_date > requested_on + ZakatAssessment::Rates::MAX_QUOTE_AGE_DAYS

      retrieved_at < now - 1.hour
    when "unsupported", "not_found", "invalid"
      retrieved_at < now - 1.day
    else
      retrieved_at < now - 5.minutes
    end
  end

  private
    def rate_usable
      errors.add(:rate, :invalid) unless rate.present? && ExchangeRate.valid_rate?(rate)
    end

    def quoted_on_not_after_requested_on
      errors.add(:quoted_on, :invalid) if quoted_on.nil? || quoted_on > requested_on
    end
end
