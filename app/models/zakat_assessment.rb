# A user's Zakat on recorded cash report (method PS-CASH-V2; see docs/zakat/).
#
# The record holds only what the user decided or stated: the report date,
# which accounts are in it and how much of each is theirs
# (ZakatAccountChoice), their decisions about debts (ZakatDebtItem), dated
# confirmations, the Hawl dates and any sourced threshold or rate they
# entered. Balances, rates, the Nisab, debts from Sure and every result are
# derived on read by ZakatAssessment::Evaluation, so nothing here goes stale
# when the ledger changes.
#
# Every figure is reported in JOD.
class ZakatAssessment < ApplicationRecord
  METHODOLOGY_VERSION = "PS-CASH-V2".freeze
  LEGACY_METHODOLOGY_VERSION = "PS-CASH-V1".freeze
  INPUTS_VERSION = 2
  REPORT_CURRENCY = "JOD".freeze
  SUPPORTED_SUBTYPES = %w[checking savings].freeze
  NISAB_OVERRIDE_BASES = %w[amount gold_price].freeze
  # Dates the report can show in both calendars (Hijri 1317–1528 AH); a
  # mistyped year is rejected instead of breaking every page.
  SUPPORTED_DATES = Date.new(1900, 1, 1)..Date.new(2100, 12, 31)
  DATE_ATTRIBUTES = %i[as_of_date hawl_start_date hawl_due_date hawl_restart_date hawl_restart_due_date nisab_override_on].freeze

  belongs_to :user
  has_many :account_choices, class_name: "ZakatAccountChoice", dependent: :delete_all
  has_many :debt_items, class_name: "ZakatDebtItem", dependent: :delete_all

  enum :hawl_depletion_status, { not_depleted: "not_depleted", depleted: "depleted", unknown: "unknown" }, prefix: :hawl, validate: { allow_nil: true }

  normalizes :nisab_override_source_title, :nisab_override_source_url, with: ->(value) { value.to_s.strip.presence }

  before_validation :clear_inapplicable_inputs
  # V2 reports are in JOD. A record saved under V1 keeps its own currency here,
  # which is what its legacy threshold and debt were entered in.
  before_validation { self.currency ||= REPORT_CURRENCY }

  validates :as_of_date, presence: true
  validates :methodology_version, inclusion: { in: [ METHODOLOGY_VERSION, LEGACY_METHODOLOGY_VERSION ] }
  validates :hijri_offset_days, inclusion: { in: -2..2 }
  validate :as_of_date_not_in_future
  validate :dates_in_supported_range
  validate :hawl_dates_in_order
  validate :nisab_override_complete
  validate :rate_overrides_well_formed

  class << self
    # The accounts the method can read for `user`: the user's finance accounts
    # that are included in reports (closed ones too, for historical dates),
    # owned by the user in Sure, manual, and ordinary checking or savings, in
    # any currency. A share grant alone is never enough.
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

    # The first report: today, every eligible account included and nothing
    # declared. Including an account is not a statement about it.
    def start_for!(user)
      transaction do
        assessment = user.create_zakat_assessment!(as_of_date: local_today_for(user))
        eligible_accounts_for(user).visible.pluck(:id).each do |account_id|
          assessment.account_choices.create!(account_id: account_id, included: true)
        end
        assessment
      end
    rescue ActiveRecord::RecordNotUnique
      user.reload.zakat_assessment
    end

    def local_today_for(user)
      zone = user.family&.resolved_time_zone || Time.zone
      Time.current.in_time_zone(zone).to_date
    end
  end

  def eligible_accounts
    self.class.eligible_accounts_for(user)
  end

  def local_today
    self.class.local_today_for(user)
  end

  def included_account_ids
    account_choices.select(&:included?).map(&:account_id)
  end

  def choice_for(account)
    account_choices.find { |choice| choice.account_id == account.id }
  end

  # Eligible accounts the user has not yet included or left out. They are
  # shown as new and never added silently.
  def undecided_accounts
    decided = account_choices.map(&:account_id)
    eligible_accounts.visible.where.not(id: decided).alphabetically
  end

  # What a coverage confirmation covers: the accounts included when it was
  # shown, so one added in between is not confirmed without being seen.
  def coverage_fingerprint
    Digest::SHA256.hexdigest(included_account_ids.map(&:to_s).sort.join(","))
  end

  def coverage_confirmed?
    coverage_confirmed_on == as_of_date && Array(coverage_confirmed_account_ids).map(&:to_s).sort == included_account_ids.map(&:to_s).sort
  end

  def confirm_coverage!
    update!(coverage_confirmed_on: as_of_date, coverage_confirmed_account_ids: included_account_ids)
  end

  def debts_confirmed?(fingerprint)
    debts_confirmed_on == as_of_date && debts_confirmed_fingerprint == fingerprint
  end

  def confirm_debts!(fingerprint)
    update!(debts_confirmed_on: as_of_date, debts_confirmed_fingerprint: fingerprint)
  end

  # A rate the user entered for `currency`, when its date serves `on`.
  def rate_override_for(currency, on)
    entry = (rate_overrides || {})[currency]
    return nil if entry.blank?

    rate_on = Date.iso8601(entry["on"].to_s)
    return nil unless rate_on.between?(on - ZakatAssessment::Rates::MAX_QUOTE_AGE_DAYS, on)

    { rate: BigDecimal(entry["rate"].to_s), on: rate_on, source_title: entry["source_title"], source_url: entry["source_url"] }
  rescue ArgumentError, TypeError, Date::Error
    nil
  end

  def set_rate_override(currency, rate:, on:, source_title:, source_url: nil)
    overrides = (rate_overrides || {}).dup
    overrides[currency] = { "rate" => rate.to_s, "on" => on.to_s, "source_title" => source_title.to_s.strip, "source_url" => source_url.to_s.strip.presence }
    self.rate_overrides = overrides
  end

  def clear_rate_override(currency)
    self.rate_overrides = (rate_overrides || {}).except(currency)
  end

  def hijri(date)
    ZakatAssessment::Hijri.from_date(date, offset: hijri_offset_days)
  end

  # The start of the lunar year being counted: the Hawl start, or the day
  # Nisab was reached again after all cash ran out (rule R15, S20).
  def hawl_cycle_start
    hawl_depleted? ? hawl_restart_date : hawl_start_date
  end

  # One Hijri year after the cycle start, in the report's Hijri calendar.
  def calculated_hawl_due_date
    start = hawl_cycle_start
    start && SUPPORTED_DATES.cover?(start) ? hijri(start).anniversary.to_date(offset: hijri_offset_days) : nil
  end

  # A due date the user entered (an earlier setup, or a local correction)
  # wins over the calculated one, which the report shows beside it.
  def manual_hawl_due_date
    hawl_depleted? ? hawl_restart_due_date : hawl_due_date
  end

  def hawl_due_date_in_use
    manual_hawl_due_date || calculated_hawl_due_date
  end

  def evaluation(today: local_today)
    ZakatAssessment::Evaluation.new(self, today: today)
  end

  # Converts a record saved before per-account choices, debts in their own
  # currency and dated thresholds (inputs_version 1). Nothing it said is
  # widened: answers carry over only for the date and accounts they were
  # given for, a threshold or debt keeps its own currency, and the legacy
  # columns stay as they were.
  def upgrade_legacy_inputs!
    return if inputs_version >= INPUTS_VERSION

    transaction do
      ZakatAssessment::LegacyUpgrade.new(self).apply
      self.inputs_version = INPUTS_VERSION
      self.methodology_version = METHODOLOGY_VERSION
      save!(validate: false)
    end
  end

  private
    def clear_inapplicable_inputs
      unless hawl_depleted?
        self.hawl_restart_date = nil
        self.hawl_restart_due_date = nil
      end

      case nisab_override_basis
      when "amount" then self.nisab_override_gold_price = nil
      when "gold_price" then self.nisab_override_amount = nil
      when nil, ""
        self.nisab_override_basis = nil
        self.nisab_override_amount = nil
        self.nisab_override_gold_price = nil
        self.nisab_override_on = nil
        self.nisab_override_source_title = nil
        self.nisab_override_source_url = nil
      end
    end

    def dates_in_supported_range
      DATE_ATTRIBUTES.each do |attribute|
        value = public_send(attribute)
        errors.add(attribute, :out_of_range) if value && !SUPPORTED_DATES.cover?(value)
      end
    end

    def as_of_date_not_in_future
      return if as_of_date.blank?

      errors.add(:as_of_date, :in_future) if as_of_date > local_today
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

    def nisab_override_complete
      return if nisab_override_basis.blank?

      unless NISAB_OVERRIDE_BASES.include?(nisab_override_basis)
        errors.add(:nisab_override_basis, :inclusion)
        return
      end

      if nisab_override_basis == "amount"
        errors.add(:nisab_override_amount, :greater_than, count: 0) unless nisab_override_amount.to_d.positive?
      else
        errors.add(:nisab_override_gold_price, :greater_than, count: 0) unless nisab_override_gold_price.to_d.positive?
      end

      if nisab_override_on.blank?
        errors.add(:nisab_override_on, :blank)
      elsif nisab_override_on > local_today
        errors.add(:nisab_override_on, :in_future)
      end

      errors.add(:nisab_override_source_title, :blank) if nisab_override_source_title.blank?
      errors.add(:nisab_override_source_title, :too_long, count: 255) if nisab_override_source_title.to_s.length > 255
      errors.add(:nisab_override_source_url, :invalid) unless web_link?(nisab_override_source_url)
    end

    def rate_overrides_well_formed
      (rate_overrides || {}).each do |currency, entry|
        valid = currency.to_s.match?(/\A[A-Z]{3}\z/) && entry.is_a?(Hash) &&
          ExchangeRate.valid_rate?(entry["rate"]) && entry["source_title"].present? &&
          web_link?(entry["source_url"]) && valid_past_date?(entry["on"])
        errors.add(:rate_overrides, :invalid) unless valid
      end
    end

    def valid_past_date?(value)
      date = Date.iso8601(value.to_s)
      date <= local_today
    rescue Date::Error
      false
    end

    # Blank is allowed; anything else must be an http(s) link with a host.
    def web_link?(value)
      return true if value.blank?

      uri = URI.parse(value.to_s)
      uri.is_a?(URI::HTTP) && uri.host.present? && value.to_s.length <= 2048
    rescue URI::InvalidURIError
      false
    end
end
