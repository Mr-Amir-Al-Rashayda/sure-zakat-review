# Shows a date typed in one calendar in both, as the server will save it, so
# the preview, the saved date and the report always agree.
class ZakatReports::DatePreviewsController < ApplicationController
  include ZakatReportScoped

  def show
    @date = ZakatAssessment::DateInput.new(params, prefix: :date, offset: @assessment.hijri_offset_days).date
    render partial: "zakat_reports/date_previews/preview", locals: { date: @date, frame_id: params[:frame].to_s.gsub(/[^a-z0-9_-]/i, "") }
  end
end
