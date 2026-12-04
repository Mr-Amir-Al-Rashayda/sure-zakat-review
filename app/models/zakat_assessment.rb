# A user's saved inputs for the "Zakat on recorded cash" report (PS-CASH-V1).
#
# The record holds only what the user supplies: the date, the accounts, the
# dated Nisab with its source, the debt choice, the Hawl dates and the
# confirmations. Everything calculated (balances, base, verdict, amounts) is
# derived on read by ZakatAssessment::Evaluation from Sure's own balances, so
# nothing here can go stale when the ledger changes.
#
# See docs/zakat/ for the method, its sources and its limits.
class ZakatAssessment < ApplicationRecord
  METHODOLOGY_VERSION = "PS-CASH-V1".freeze
  SUPPORTED_SUBTYPES = %w[checking savings].freeze

  belongs_to :user

  # A nil status means the user has not answered yet; the report shows that as
  # incomplete rather than assuming an answer.
  enum :ownership_status, { confirmed: "confirmed", unknown: "unknown" }, prefix: :ownership, validate: { allow_nil: true }
  enum :coverage_status, { complete: "complete", incomplete: "incomplete", unknown: "unknown" }, prefix: :coverage, validate: { allow_nil: true }
  enum :restricted_funds_status, { none: "none", present: "present", unknown: "unknown" }, prefix: :restricted_funds, validate: { allow_nil: true }
  enum :interest_status, { none: "none", present: "present", unknown: "unknown" }, prefix: :interest, validate: { allow_nil: true }
  enum :nisab_kind, { published: "published", estimated: "estimated" }, prefix: :nisab, validate: { allow_nil: true }
  enum :debt_status, { none: "none", confirmed: "confirmed", unknown: "unknown" }, prefix: :debt, validate: { allow_nil: true }
  enum :hawl_start_status, { confirmed: "confirmed", unknown: "unknown" }, prefix: :hawl_start, validate: { allow_nil: true }
  enum :hawl_depletion_status, { not_depleted: "not_depleted", depleted: "depleted", unknown: "unknown" }, prefix: :hawl, validate: { allow_nil: true }

  normalizes :account_ids, with: ->(ids) { Array(ids).compact_blank.map(&:to_s).uniq.sort }
  normalizes :nisab_source_title, :nisab_source_url, with: ->(value) { value.to_s.strip.presence }

  before_validation :derive_currency
  before_validation :clear_inapplicable_inputs

  validates :as_of_date, presence: true
  validates :methodology_version, inclusion: { in: [ METHODOLOGY_VERSION ] }
  validate :as_of_date_not_in_future
  validate :accounts_selectable
  validates :currency, presence: true, if: -> { account_ids.any? }
  validates :nisab_amount, numericality: { greater_than: 0 }, allow_nil: true
  validates :nisab_source_title, length: { maximum: 255 }
  validates :nisab_source_url, length: { maximum: 2048 }
  validate :nisab_source_url_is_web_link
  validate :nisab_source_date_not_in_future
  validates :debt_amount, presence: true, numericality: { greater_than: 0 }, if: :debt_confirmed?
  validate :hawl_dates_in_order

  class << self
    # The accounts PS-CASH-V1 can read for `user`: the user's finance accounts
    # that are included in reports (closed ones too, for historical dates),
    # owned by the user in Sure, manual, and ordinary checking or savings.
    # A share grant alone is never enough.
    def eligible_accounts_for(user)
      user.finance_accounts
        .included_in_reports
        .historical
        .manual
        .where(owner_id: user.id, accountable_type: "Depository")
        .where(accountable_id: Depository.where(subtype: SUPPORTED_SUBTYPES).select(:id))
    end

    # The user's own accounts that hold wealth this method cannot read (other
    # Depository subtypes, linked accounts). Shown as a coverage hint only.
    def unsupported_owned_accounts_for(user)
      user.finance_accounts
        .included_in_reports
        .visible
        .where(owner_id: user.id, classification: "asset")
        .where.not(id: eligible_accounts_for(user).select(:id))
    end
  end

  def eligible_accounts
    self.class.eligible_accounts_for(user)
  end

  # The date, accounts and currency the confirmations were given for. A change
  # to any of them asks the user to confirm again before an amount is called
  # due (spec §6.2, §10).
  def current_scope
    { "as_of" => as_of_date&.iso8601, "account_ids" => account_ids.sort, "currency" => currency }
  end

  def attestations_current?
    attested_scope.present? && attested_scope == current_scope
  end

  # Records the confirmations as given for the current scope, with the pooled
  # balance on the Hawl start date that the start confirmation rested on.
  def attest!(hawl_start_balance:)
    self.attested_scope = current_scope
    self.attested_hawl_start_balance = hawl_start_balance
    self.attested_at = Time.current
  end

  def evaluation
    ZakatAssessment::Evaluation.new(self)
  end

  private
    def derive_currency
      currencies = eligible_accounts.where(id: account_ids).distinct.pluck(:currency)
      self.currency = currencies.first if currencies.one?
    end

    # Values that belong to another answer are dropped, so a later change of
    # answer cannot revive a stale figure.
    def clear_inapplicable_inputs
      self.debt_amount = nil unless debt_confirmed?
      unless hawl_depleted?
        self.hawl_restart_date = nil
        self.hawl_restart_due_date = nil
      end
    end

    def as_of_date_not_in_future
      return if as_of_date.blank?

      errors.add(:as_of_date, :in_future) if as_of_date > Date.current
    end

    # The error never says which id failed or why, so a forged or revoked id
    # reveals nothing about the account behind it.
    def accounts_selectable
      if account_ids.empty?
        errors.add(:account_ids, :blank)
        return
      end

      eligible = eligible_accounts.where(id: account_ids)
      if eligible.count != account_ids.size
        errors.add(:account_ids, :not_selectable)
      elsif eligible.distinct.count(:currency) > 1
        errors.add(:account_ids, :mixed_currencies)
      end
    end

    def nisab_source_url_is_web_link
      return if nisab_source_url.blank?

      uri = URI.parse(nisab_source_url)
      errors.add(:nisab_source_url, :invalid) unless uri.is_a?(URI::HTTP) && uri.host.present?
    rescue URI::InvalidURIError
      errors.add(:nisab_source_url, :invalid)
    end

    def nisab_source_date_not_in_future
      return if nisab_source_date.blank?

      errors.add(:nisab_source_date, :in_future) if nisab_source_date > Date.current
    end

    def hawl_dates_in_order
      if hawl_start_date && as_of_date && hawl_start_date > as_of_date
        errors.add(:hawl_start_date, :after_as_of)
      end

      if hawl_start_date && hawl_due_date && hawl_due_date <= hawl_start_date
        errors.add(:hawl_due_date, :not_after_start)
      end

      return unless hawl_depleted?

      if hawl_restart_date && hawl_start_date && hawl_restart_date <= hawl_start_date
        errors.add(:hawl_restart_date, :not_after_start)
      end

      if hawl_restart_date && as_of_date && hawl_restart_date > as_of_date
        errors.add(:hawl_restart_date, :after_as_of)
      end

      if hawl_restart_date && hawl_restart_due_date && hawl_restart_due_date <= hawl_restart_date
        errors.add(:hawl_restart_due_date, :not_after_start)
      end
    end
end
