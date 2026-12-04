# Turns a report saved under PS-CASH-V1 (one currency, report-wide answers)
# into per-account choices and debt items, without widening anything the user
# said. Called once, from ZakatAssessment#upgrade_legacy_inputs!.
#
#   - Answers count only if they were confirmed for the saved date and
#     accounts (the V1 attested scope); otherwise they are left unanswered.
#   - The selected accounts stay included; eligible accounts that were not
#     selected stay out. Accounts no longer eligible are dropped.
#   - "All cash is mine" becomes "All mine" on each selected account;
#     restricted-funds and interest answers apply to each selected account.
#   - A threshold in JOD becomes the user's dated threshold with its source;
#     one in another currency is kept untouched in the legacy columns and is
#     never read as JOD (the report asks for a JOD threshold instead).
#   - A confirmed debt becomes a debt in its original currency, due on the
#     saved date. The debts confirmation carries over only when Sure has no
#     liability of its own to suggest for that date.
#   - The Hawl start and due dates stay as entered; the start is asked again
#     only if the recorded cash on that day has changed since.
class ZakatAssessment::LegacyUpgrade
  OWNERSHIP = { "confirmed" => "all_mine", "unknown" => "not_sure" }.freeze

  def initialize(assessment)
    @assessment = assessment
  end

  def apply
    selected = Array(assessment[:account_ids]).map(&:to_s)
    eligible = assessment.eligible_accounts.pluck(:id).map(&:to_s)
    scope_current = legacy_scope_current?

    eligible.each do |account_id|
      choice = assessment.account_choices.find_or_initialize_by(account_id: account_id)
      next if choice.persisted?

      choice.included = selected.include?(account_id)
      if choice.included? && scope_current
        choice.ownership = OWNERSHIP[assessment[:ownership_status]]
        choice.restricted_status = assessment[:restricted_funds_status]
        choice.interest_status = assessment[:interest_status]
      end
      choice.save!
    end
    assessment.account_choices.reset

    if scope_current && assessment[:coverage_status] == "complete"
      assessment.coverage_confirmed_on = assessment.as_of_date
      assessment.coverage_confirmed_account_ids = assessment.account_choices.select(&:included?).map(&:account_id)
    end

    upgrade_nisab
    upgrade_debts(scope_current)
    upgrade_hawl(scope_current)
  end

  private
    attr_reader :assessment

    def legacy_scope_current?
      scope = assessment.attested_scope
      scope.present? &&
        scope["as_of"] == assessment.as_of_date&.iso8601 &&
        Array(scope["account_ids"]).sort == Array(assessment[:account_ids]).map(&:to_s).sort &&
        scope["currency"] == assessment[:currency]
    end

    def upgrade_nisab
      return if assessment[:nisab_amount].blank? || assessment.nisab_override_basis.present?
      return unless assessment[:currency] == ZakatAssessment::REPORT_CURRENCY

      assessment.nisab_override_basis = "amount"
      assessment.nisab_override_amount = assessment[:nisab_amount]
      assessment.nisab_override_on = assessment[:nisab_source_date] || assessment.as_of_date
      assessment.nisab_override_source_title = assessment[:nisab_source_title].presence || I18n.t("zakat_reports.legacy.nisab_source", default: "Threshold from your earlier setup")
      assessment.nisab_override_source_url = assessment[:nisab_source_url]
    end

    def upgrade_debts(scope_current)
      if assessment[:debt_status] == "confirmed" && assessment[:debt_amount].to_d.positive? && assessment[:currency].present?
        assessment.debt_items.create!(
          kind: "manual",
          name: I18n.t("zakat_reports.legacy.debt_name", default: "Debt from your earlier setup"),
          amount: assessment[:debt_amount],
          currency: assessment[:currency],
          due_on: assessment.as_of_date
        )
      end
      assessment.debt_items.reset

      return unless scope_current && %w[none confirmed].include?(assessment[:debt_status])

      reader = ZakatAssessment::DebtReader.new(assessment)
      lines = reader.lines
      return if lines.any? { |line| line.kind != :manual }

      assessment.debts_confirmed_on = assessment.as_of_date
      assessment.debts_confirmed_fingerprint = ZakatAssessment::Evaluation.debts_fingerprint(lines)
    end

    # V1 used the Hawl only when its start was confirmed for the saved scope.
    # Otherwise the dates stay on screen but count as unconfirmed (no
    # evidence), and the depletion answer is not carried over.
    def upgrade_hawl(scope_current)
      return if assessment.hawl_start_date.blank?

      assessment.hawl_start_source = "legacy"
      confirmed = scope_current && assessment[:hawl_start_status] == "confirmed"
      unless confirmed
        assessment.hawl_depletion_status = nil
        return
      end

      recorded = assessment.attested_hawl_start_balance
      return if recorded.nil?

      balances = ZakatAssessment::CashReader.new(assessment).balances_on(assessment.hawl_start_date)
      return if balances.values.any?(&:nil?) || balances.values.sum(BigDecimal("0")) != recorded

      assessment.hawl_start_evidence = balances.transform_keys(&:to_s).transform_values(&:to_s)
    end
end
