# Past Hawl years: each completed Hijri year read from the records as of its
# own anniversary, the user's estimates (for a partial year or a year before
# the records), and the payments the user confirmed for each year. Only the
# signed-in user's own report.
class ZakatReports::PastYearsController < ApplicationController
  include ZakatReportScoped

  def index
    @evaluation = zakat_evaluation
    @years = @evaluation.past_years
    ZakatRatesJob.perform_later(@assessment) if @evaluation.missing_quotes.any?

    estimates = @assessment.past_year_estimates.order(hawl_end_on: :desc).to_a
    record_ends = @years.map(&:end_on)
    @year_estimates = estimates.select { |estimate| record_ends.include?(estimate.hawl_end_on) }.index_by(&:hawl_end_on)
    @estimates = estimates - @year_estimates.values
    @payments = @assessment.payments.order(:paid_on).group_by(&:hawl_end_on)
    @first_record = @evaluation.hawl_series.first&.date
    estimate_for = Date.iso8601(params[:estimate_for]) rescue nil
    @estimate = ZakatPastYear.new(zakat_assessment: @assessment, hawl_end_on: estimate_for)
  end
end
