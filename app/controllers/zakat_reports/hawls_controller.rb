# The Hawl comes from Sure's dated records (see ZakatAssessment::Evaluation);
# the user only corrects how the Hijri calendar falls locally: a day offset,
# or the completion date of the current Hawl year after a local sighting.
class ZakatReports::HawlsController < ApplicationController
  include ZakatReportScoped

  def edit
    @evaluation = zakat_evaluation
  end

  def update
    @evaluation = zakat_evaluation
    values = params.fetch(:zakat_assessment, {})
    @assessment.hijri_offset_days = values[:hijri_offset_days] if values.key?(:hijri_offset_days)

    info = @evaluation.hawl_info
    due = zakat_date_param(values, :hawl_due_date)
    shown = values[:hawl_due_date_shown].to_s
    @assessment.errors.add(:hawl_due_date, :invalid) if due == :invalid

    moved_to = nil
    if values[:use_calculated_due_date] == "1"
      @assessment.hawl_start_date = nil
      @assessment.hawl_due_date = nil
      moved_to = info&.calculated_due
    elsif due.is_a?(Date) && due.iso8601 != shown && info
      # Kept with the Hawl year it corrects; a different year in the records
      # uses its own calculated date again.
      @assessment.hawl_start_date = info.cycle_start
      @assessment.hawl_due_date = due
      moved_to = due
    end

    if @assessment.errors.none? && @assessment.save
      # Payments already recorded for this year stay with it under its new date.
      @assessment.move_year!(info&.due, moved_to)
      back_to_report(anchor: "zakat-hawl", notice: t(".saved"))
    else
      render :edit, status: :unprocessable_entity
    end
  end
end
