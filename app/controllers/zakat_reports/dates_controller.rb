# The report date, entered in either calendar. Changing it keeps every
# choice; answers given for a specific date (coverage, debts, a share from a
# later date) are asked again only for the new date.
class ZakatReports::DatesController < ApplicationController
  include ZakatReportScoped

  def edit
  end

  def update
    date = zakat_date_param(params[:zakat_assessment], :as_of_date)

    if date.is_a?(Date)
      @assessment.as_of_date = date
      return back_to_report(notice: t(".saved")) if @assessment.save
    else
      @assessment.errors.add(:as_of_date, date == :invalid ? :invalid : :blank)
    end

    render :edit, status: :unprocessable_entity
  end
end
