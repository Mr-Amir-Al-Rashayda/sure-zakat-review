# Builds the report for a saved ZakatAssessment on read: the verified cash
# from CashReader, the user's inputs turned into blocking reasons and a Hawl
# state, and the PS-CASH-V1 result from Policy. Nothing is persisted.
class ZakatAssessment::Evaluation
  attr_reader :assessment

  delegate :readings, :stale_accounts, :partial, to: :snapshot

  def initialize(assessment)
    @assessment = assessment
  end

  def result
    @result ||= ZakatAssessment::Policy.new(policy_input).result
  end

  def snapshot
    @snapshot ||= reader.snapshot
  end

  def hawl
    @hawl ||= evaluate_hawl
  end

  # Every reason the inputs or the data block a result, in the order the
  # report lists them.
  def input_reasons
    @input_reasons ||= [].tap do |reasons|
      reasons << :attestations_need_reconfirmation unless assessment.attestations_current?

      case assessment.ownership_status
      when nil then reasons << :ownership_unanswered
      when "unknown" then reasons << :ownership_unconfirmed
      end

      case assessment.coverage_status
      when nil then reasons << :coverage_unanswered
      when "incomplete", "unknown" then reasons << :coverage_incomplete
      end

      case assessment.restricted_funds_status
      when "present" then reasons << :restricted_funds_review
      when nil, "unknown" then reasons << :restricted_funds_unknown
      end

      case assessment.interest_status
      when "present" then reasons << :interest_review
      when nil, "unknown" then reasons << :interest_unknown
      end

      if assessment.nisab_amount.present?
        reasons << :nisab_source_missing if assessment.nisab_source_title.blank?
        reasons << :nisab_unconfirmed unless assessment.nisab_applicability_confirmed?
      end
    end
  end

  private
    def reader
      @reader ||= ZakatAssessment::CashReader.new(assessment)
    end

    def policy_input
      ZakatAssessment::Policy::Input.new(
        as_of: assessment.as_of_date,
        currency: assessment.currency,
        data_status: snapshot.data_status,
        cash_total: snapshot.cash_total,
        blocking_reasons: snapshot.blocking_reasons + input_reasons,
        nisab_amount: assessment.nisab_amount,
        nisab_kind: assessment.nisab_kind,
        debt_status: assessment.debt_status,
        debt_amount: assessment.debt_amount,
        hawl: hawl
      )
    end

    # Spec §6. The Hawl is only as certain as the user's dated confirmations:
    # a missing date or a "don't know" leaves it unknown, a change to what the
    # confirmation rested on asks for it again, and the date of the report is
    # compared with the user's own Gregorian date for the lunar anniversary
    # (never with an account's creation date or a fixed day count).
    def evaluate_hawl
      unknown = ZakatAssessment::Policy::Hawl.unknown
      return ZakatAssessment::Policy::Hawl.new(status: :needs_reconfirmation, due_date: nil) unless assessment.attestations_current?
      return unknown unless assessment.hawl_start_confirmed? && assessment.hawl_start_date && assessment.hawl_due_date

      due_date =
        if assessment.hawl_not_depleted?
          return reconfirm(assessment.hawl_due_date) if start_premise_changed? || recorded_depletion?

          assessment.hawl_due_date
        elsif assessment.hawl_depleted?
          # R15/S20: a new cycle from Nisab being reached again; without both of
          # its dates the Hawl stays unconfirmed.
          assessment.hawl_restart_due_date if assessment.hawl_restart_date
        end
      return unknown if due_date.nil?

      as_of = assessment.as_of_date
      status = if as_of < due_date then :not_elapsed
      elsif as_of == due_date then :confirmed
      else :past_due
      end
      ZakatAssessment::Policy::Hawl.new(status: status, due_date: due_date)
    end

    def reconfirm(due_date)
      ZakatAssessment::Policy::Hawl.new(status: :needs_reconfirmation, due_date: due_date)
    end

    # The pooled balance on the start date was recorded with the confirmation.
    # A historical correction that changed it asks for the start again; one
    # that only moved later or ending cash leaves the confirmation standing.
    def start_premise_changed?
      recorded = assessment.attested_hawl_start_balance
      return false if recorded.nil?

      current = reader.pool_balance_on(assessment.hawl_start_date)
      current.nil? || current != recorded
    end

    # The user confirmed some cash always remained, but the record now shows
    # the pool at zero within the cycle: that conflict needs the user, not a
    # guess (spec §6.1, last row).
    def recorded_depletion?
      period_end = [ assessment.hawl_due_date, assessment.as_of_date ].min
      reader.pool_reaches_zero_between?(assessment.hawl_start_date, period_end)
    end
end
