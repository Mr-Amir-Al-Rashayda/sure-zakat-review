# Past Hawl years: each completed Hijri year read from the records, the
# user's estimates for years the records don't cover, and the payments the
# user confirmed for each year. Only the signed-in user's own report.
class ZakatReports::PastYearsController < ApplicationController
  include ZakatReportScoped

  def index
    @evaluation = zakat_evaluation
    @years = @evaluation.past_years
    @estimates = @assessment.past_year_estimates.order(hawl_end_on: :desc)
    @payments = @assessment.payments.order(:paid_on).group_by(&:hawl_end_on)
    @first_record = @evaluation.hawl_series.first&.date
    @payment = @assessment.payments.build
    @estimate = @assessment.past_year_estimates.build
  end
end
