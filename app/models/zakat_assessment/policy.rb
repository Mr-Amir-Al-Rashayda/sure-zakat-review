# PS-CASH-V1: the calculation and result states, independent of how the cash
# was read. Given verified figures and the user's inputs it returns the
# result contract of spec §11–§12. It never reads the database.
#
#   base = max(cash − eligible due debt, 0)
#   zakat = 0.025 × base, when base ≥ Nisab and the Hawl is complete
#
# Precedence (spec §11), first match wins:
#   1. balances not ready              → unavailable (updating | stale | failed)
#   2. any blocking input or data gap  → unavailable (incomplete)
#   3. base below a published Nisab    → below_nisab, due 0
#   4. published Nisab met, Hawl due date still ahead → hawl_not_elapsed
#   5. estimated Nisab, Hawl not confirmed, or date past the due date
#                                      → conditional_estimate
#   6. published Nisab met, Hawl completes on the date → due_under_policy
class ZakatAssessment::Policy
  RATE = BigDecimal("0.025")
  RULE_REFS = %w[R01 R02 R03 R15].freeze
  NOT_READY_STATUSES = %i[updating stale failed].freeze

  Hawl = Data.define(:status, :due_date) do
    # status: :confirmed (completes on the date), :not_elapsed, :past_due,
    #         :unknown or :needs_reconfirmation
    def self.unknown = new(status: :unknown, due_date: nil)
  end

  Input = Data.define(
    :as_of, :currency, :data_status, :cash_total, :blocking_reasons,
    :nisab_amount, :nisab_kind, :debt_status, :debt_amount, :hawl
  )

  Result = Data.define(
    :methodology_version, :as_of, :currency, :data_status, :verdict,
    :cash_total, :eligible_due_debt, :zakatable_base,
    :nisab_amount, :nisab_kind, :meets_nisab,
    :hawl_status, :hawl_due_date, :rate,
    :due_amount, :estimated_amount,
    :reasons, :conditions, :rule_refs
  )

  def initialize(input)
    @input = input
  end

  def result
    return unavailable(input.data_status) if NOT_READY_STATUSES.include?(input.data_status)

    reasons = blocking_reasons
    return unavailable(:incomplete, reasons:) if reasons.any?

    if nisab_published? && !meets_nisab?
      build(verdict: :below_nisab, due_amount: BigDecimal("0"))
    elsif nisab_published? && hawl.status == :not_elapsed
      build(verdict: :hawl_not_elapsed)
    elsif conditions.any?
      build(verdict: :conditional_estimate, estimated_amount: (zakat_on_base if meets_nisab?), conditions:)
    else
      build(verdict: :due_under_policy, due_amount: zakat_on_base)
    end
  end

  private
    attr_reader :input

    def hawl
      input.hawl || Hawl.unknown
    end

    def nisab_published?
      input.nisab_kind&.to_sym == :published
    end

    # Spec §11 row 2: anything that leaves the base or the threshold unknown.
    def blocking_reasons
      reasons = Array(input.blocking_reasons).dup
      reasons << :cash_unverified if input.cash_total.nil? && reasons.empty?
      reasons << :nisab_missing if input.nisab_amount.nil? || input.nisab_kind.nil?
      reasons << :nisab_not_positive if input.nisab_amount && input.nisab_amount <= 0
      case input.debt_status&.to_sym
      when nil then reasons << :debt_unanswered
      when :unknown then reasons << :debt_unknown
      when :confirmed then reasons << :debt_amount_missing unless input.debt_amount&.positive?
      end
      reasons.uniq
    end

    # Spec §11 row 5: why a ready result is still only an estimate.
    def conditions
      @conditions ||= [].tap do |list|
        list << :nisab_estimated unless nisab_published?
        case hawl.status
        when :unknown then list << :hawl_unknown
        when :needs_reconfirmation then list << :hawl_needs_reconfirmation
        when :past_due then list << :hawl_past_due
        when :not_elapsed then list << :hawl_not_elapsed
        end
      end
    end

    def eligible_due_debt
      input.debt_status&.to_sym == :confirmed ? input.debt_amount : BigDecimal("0")
    end

    def zakatable_base
      return nil if input.cash_total.nil?

      [ input.cash_total - eligible_due_debt, BigDecimal("0") ].max
    end

    # Exact decimals, before any rounding for display; equality meets Nisab.
    def meets_nisab?
      zakatable_base >= input.nisab_amount
    end

    # Rounded to the currency's minor unit only after multiplying.
    def zakat_on_base
      (zakatable_base * RATE).round(Money::Currency.new(input.currency).default_precision, BigDecimal::ROUND_HALF_UP)
    end

    def unavailable(data_status, reasons: [])
      Result.new(
        methodology_version: ZakatAssessment::METHODOLOGY_VERSION,
        as_of: input.as_of,
        currency: input.currency,
        data_status: data_status,
        verdict: :unavailable,
        # Only the parts that can be trusted on their own (spec §11 row 2).
        cash_total: (input.cash_total if data_status == :incomplete),
        eligible_due_debt: (input.debt_amount if data_status == :incomplete && input.debt_status&.to_sym == :confirmed),
        zakatable_base: nil,
        nisab_amount: input.nisab_amount,
        nisab_kind: input.nisab_kind&.to_sym,
        meets_nisab: nil,
        hawl_status: hawl.status,
        hawl_due_date: hawl.due_date,
        rate: RATE,
        due_amount: nil,
        estimated_amount: nil,
        reasons: reasons,
        conditions: [],
        rule_refs: RULE_REFS
      )
    end

    def build(verdict:, due_amount: nil, estimated_amount: nil, conditions: [])
      Result.new(
        methodology_version: ZakatAssessment::METHODOLOGY_VERSION,
        as_of: input.as_of,
        currency: input.currency,
        data_status: :ready,
        verdict: verdict,
        cash_total: input.cash_total,
        eligible_due_debt: eligible_due_debt,
        zakatable_base: zakatable_base,
        nisab_amount: input.nisab_amount,
        nisab_kind: input.nisab_kind&.to_sym,
        meets_nisab: meets_nisab?,
        hawl_status: hawl.status,
        hawl_due_date: hawl.due_date,
        rate: RATE,
        due_amount: due_amount,
        estimated_amount: estimated_amount,
        reasons: [],
        conditions: conditions,
        rule_refs: RULE_REFS
      )
    end
end
