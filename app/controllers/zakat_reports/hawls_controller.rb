# The Hawl (lunar year) for the user's Zakat report: when it started, whether
# all cash ever ran out since, a corrected due date if the local calendar
# differs, and the Hijri day correction. Saving a start records the balances
# Sure shows for that day, so a later correction to them can ask again.
class ZakatReports::HawlsController < ApplicationController
  include ZakatReportScoped

  def edit
    @evaluation = zakat_evaluation
  end

  def update
    attributes = params.fetch(:zakat_assessment, {}).permit(:hawl_depletion_status, :hijri_offset_days, :use_calculated_due_date, :start_source)
    @assessment.hijri_offset_days = attributes[:hijri_offset_days] if attributes.key?(:hijri_offset_days)
    @assessment.hawl_depletion_status = attributes[:hawl_depletion_status].presence if attributes.key?(:hawl_depletion_status)

    start = zakat_date_param(params[:zakat_assessment], :hawl_start_date)
    restart = zakat_date_param(params[:zakat_assessment], :hawl_restart_date)
    @assessment.errors.add(:hawl_start_date, :invalid) if start == :invalid
    @assessment.errors.add(:hawl_restart_date, :invalid) if restart == :invalid

    if start.is_a?(Date) && start != @assessment.hawl_start_date
      @assessment.hawl_start_date = start
      @assessment.hawl_start_source = attributes[:start_source] == "suggested" ? "suggested" : "manual"
      # A due date typed for an earlier start no longer applies.
      @assessment.hawl_due_date = nil
    end
    @assessment.hawl_restart_date = restart if restart.is_a?(Date)

    # A completion date the user corrects (local sighting) replaces the
    # calculated one for this cycle; left blank, the calculation stands. The
    # form shows the date already saved, so only a date the user actually
    # changed is taken: a resubmitted old date never follows a new start.
    due = zakat_date_param(params[:zakat_assessment], :hawl_due_date)
    shown = params.dig(:zakat_assessment, :hawl_due_date_shown).to_s
    @assessment.errors.add(:hawl_due_date, :invalid) if due == :invalid
    if due.is_a?(Date) && due.iso8601 != shown
      @assessment.hawl_depleted? ? @assessment.hawl_restart_due_date = due : @assessment.hawl_due_date = due
    end

    if attributes[:use_calculated_due_date] == "1"
      @assessment.hawl_due_date = nil
      @assessment.hawl_restart_due_date = nil
    end

    # "No, it never all ran out" covers the year as it stands now; a zero
    # recorded later asks again.
    @assessment.hawl_continuity_confirmed_through =
      (@assessment.hawl_not_depleted? ? [ @assessment.hawl_due_date_in_use, @assessment.as_of_date ].compact.min : nil)

    if @assessment.errors.none? && @assessment.valid?
      record_start_evidence
      @assessment.save!
      back_to_report(anchor: "zakat-hawl", notice: t(".saved"))
    else
      @evaluation = zakat_evaluation
      render :edit, status: :unprocessable_entity
    end
  end

  private
    # The user confirms the start against what Sure shows for that day now.
    def record_start_evidence
      return if @assessment.hawl_start_date.nil?
      return unless @assessment.hawl_start_date_changed? || @assessment.hawl_start_evidence.blank? || params[:confirm_start] == "1"

      balances = ZakatAssessment::CashReader.new(@assessment).balances_on(@assessment.hawl_start_date)
      @assessment.hawl_start_evidence = balances.transform_keys(&:to_s).transform_values { |value| value&.to_s }
      @assessment.hawl_start_source ||= "manual"
    end
end
