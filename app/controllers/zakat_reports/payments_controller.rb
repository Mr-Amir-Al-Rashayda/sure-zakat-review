# Recording (or removing) a Zakat payment the user confirms for a Hawl year.
class ZakatReports::PaymentsController < ApplicationController
  include ZakatReportScoped

  def create
    payment = @assessment.payments.build(params.require(:zakat_payment).permit(:hawl_end_on, :amount, :paid_on, :note))
    if payment.save
      redirect_to zakat_report_past_years_path(year: payment.hawl_end_on.iso8601, anchor: "zakat-past-years-browser"), notice: t(".saved")
    else
      redirect_to zakat_report_past_years_path(year: payment.hawl_end_on&.iso8601, anchor: "zakat-past-years-browser"),
                  alert: payment.errors.full_messages.to_sentence
    end
  end

  def destroy
    payment = @assessment.payments.find(params[:id])
    payment.destroy!
    redirect_to zakat_report_past_years_path(year: payment.hawl_end_on.iso8601, anchor: "zakat-past-years-browser"), notice: t(".removed")
  end
end
