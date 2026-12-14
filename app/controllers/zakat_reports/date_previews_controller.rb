# Shows a date typed in one calendar in both, as the server will save it.
class ZakatReports::DatePreviewsController < ApplicationController
  include ZakatReportScoped

  def show
    offset = params[:offset].presence_in(%w[-2 -1 0 1 2])&.to_i || @assessment.hijri_offset_days
    date = ZakatAssessment::DateInput.new(params, prefix: :date, offset: offset).date

    respond_to do |format|
      format.html do
        render partial: "zakat_reports/date_previews/preview",
               locals: { date: date, frame_id: params[:frame].to_s.gsub(/[^a-z0-9_-]/i, "") }
      end
      format.json do
        hijri = if date.is_a?(Date) && ZakatAssessment::SUPPORTED_DATES.cover?(date)
          ZakatAssessment::Hijri.from_date(date, offset: offset)
        end
        render json: {
          date: (date.iso8601 if date.is_a?(Date)),
          date_hijri_day: hijri&.day, date_hijri_month: hijri&.month, date_hijri_year: hijri&.year,
          invalid: date == :invalid, text: date.is_a?(Date) ? helpers.zakat_date(date, offset: offset) : (t("zakat_reports.date_input.invalid") if date == :invalid)
        }
      end
    end
  end
end
