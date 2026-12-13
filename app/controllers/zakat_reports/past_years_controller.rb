# Past Hawl years: each completed Hijri year read from the records as of its
# own anniversary, the user's estimates (for a partial year or a year before
# the records), and the payments the user confirmed for each year. One year
# is shown at a time, chosen from the list of all of them (?year=YYYY-MM-DD,
# the year's last day; the newest by default). Only the signed-in user's own
# report.
class ZakatReports::PastYearsController < ApplicationController
  include ZakatReportScoped

  # One year in the list: read from the records (year), the user's estimate
  # (estimate), or a partial record year with the user's estimate leading.
  Entry = Data.define(:end_on, :year, :estimate) do
    def record? = !year.nil?
    def status = (estimate || year)&.status
    def due = (estimate || year)&.due
  end

  def index
    prepare_past_years
  end

  private
    def prepare_past_years(form_year: nil)
      @evaluation = zakat_evaluation
      @history_status = @evaluation.history_status
      years = @evaluation.past_years.index_by(&:end_on)
      if @evaluation.missing_quotes.any? || @evaluation.needs_rate_series?
        ZakatRatesJob.perform_later(@assessment)
      end

      estimates = @assessment.past_year_estimates.order(:hawl_end_on).index_by(&:hawl_end_on)
      @payments = @assessment.payments.order(:paid_on).group_by(&:hawl_end_on)
      estimate_for = past_year_date(params[:estimate_for])
      chosen = past_year_date(@payment&.hawl_end_on) || past_year_date(params[:year]) || past_year_date(form_year) || estimate_for
      dates = years.keys | estimates.keys
      if @history_status != :ready
        dates |= @payments.keys.select { |date| past_year_date(date) }
      end
      # An explicit date stays selected even if a refreshed calculation no
      # longer includes its anniversary.
      dates |= [ chosen ] if chosen
      @entries = dates.sort.reverse.map do |date|
        Entry.new(end_on: date, year: years[date], estimate: estimates[date])
      end
      @selected = @entries.find { |entry| entry.end_on == chosen } || @entries.first

      # Payments outside the available year list are still shown.
      @unmatched_payments = @payments.except(*dates).values.flatten
      @first_record = @evaluation.hawl_window&.first
      @estimate ||= @assessment.past_year_estimates.build(hawl_end_on: estimate_for)
      if @selected && (@selected.record? || @selected.estimate) && past_year_date(@selected.end_on)
        if @payment&.hawl_end_on != @selected.end_on
          @payment = @assessment.payments.build(hawl_end_on: @selected.end_on, paid_on: Date.current)
        end
      else
        @payment = nil
      end
    end

    def render_past_years_with_errors(form)
      flash.now[:alert] = form.errors.full_messages.to_sentence
      prepare_past_years(form_year: form.hawl_end_on)
      render "zakat_reports/past_years/index", status: :unprocessable_entity
    end

    def past_year_date(value)
      return unless value.to_s.match?(/\A\d{4}-\d{2}-\d{2}\z/)

      date = Date.iso8601(value.to_s)
      date if ZakatAssessment::SUPPORTED_DATES.cover?(date) && date <= @assessment.as_of_date
    rescue Date::Error
      nil
    end
end
