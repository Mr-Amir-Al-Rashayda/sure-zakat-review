# The user's estimate for a Hawl year the records don't cover, and removing
# it again.
class ZakatReports::PastYearEstimatesController < ApplicationController
  include ZakatReportScoped

  def create
    estimate = @assessment.past_year_estimates.build(params.require(:zakat_past_year).permit(:hawl_end_on, :wealth, :debts, :nisab, :basis))
    if estimate.save
      redirect_to zakat_report_past_years_path(year: estimate.hawl_end_on.iso8601, anchor: "zakat-past-years-browser"), notice: t(".saved")
    else
      redirect_to zakat_report_past_years_path(anchor: "estimates"), alert: estimate.errors.full_messages.to_sentence
    end
  end

  def destroy
    @assessment.past_year_estimates.find(params[:id]).destroy!
    redirect_to zakat_report_past_years_path(anchor: "zakat-past-years-browser"), notice: t(".removed")
  end
end
