# The user's own dated Nisab for the report date, used only when no official
# publication covers that date: a JOD amount, or a dated price per gram of
# 24-karat gold, each with its source. It always counts as an estimate.
class ZakatReports::ThresholdsController < ApplicationController
  include ZakatReportScoped

  def edit
    @evaluation = zakat_evaluation
    @assessment.nisab_override_on ||= @assessment.as_of_date
    @assessment.nisab_override_basis ||= "amount"
  end

  def update
    @assessment.assign_attributes(threshold_params)
    on = zakat_date_param(params[:zakat_assessment], :nisab_override_on)
    @assessment.nisab_override_on = on == :invalid ? nil : on

    # Saved only if it will actually serve this report date, as the form says.
    window = (@assessment.as_of_date - ZakatAssessment::Rates::MAX_QUOTE_AGE_DAYS)..@assessment.as_of_date
    if @assessment.valid? && !window.cover?(@assessment.nisab_override_on)
      @assessment.errors.add(:nisab_override_on, :outside_window, days: ZakatAssessment::Rates::MAX_QUOTE_AGE_DAYS)
    end

    if @assessment.errors.none? && @assessment.save
      back_to_report(anchor: "zakat-nisab", notice: t(".saved"))
    else
      @evaluation = zakat_evaluation
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    @assessment.update!(nisab_override_basis: nil)
    back_to_report(anchor: "zakat-nisab", notice: t(".removed"))
  end

  private
    def threshold_params
      params.require(:zakat_assessment).permit(
        :nisab_override_basis, :nisab_override_amount, :nisab_override_gold_price,
        :nisab_override_source_title, :nisab_override_source_url
      )
    end
end
