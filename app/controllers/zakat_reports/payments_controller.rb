# Recording (or removing) a Zakat payment the user confirms for a Hawl year.
class ZakatReports::PaymentsController < ZakatReports::PastYearsController
  def create
    @payment = @assessment.payments.build(params.require(:zakat_payment).permit(:hawl_end_on, :amount, :paid_on, :note))
    unless payment_year_confirmed?(@payment.hawl_end_on)
      @payment.errors.add(:base, t("zakat_reports.past_years.index.selected_unavailable.pending"))
      return render_past_years_with_errors(@payment)
    end

    if @payment.save
      redirect_to zakat_report_past_years_path(year: @payment.hawl_end_on.iso8601, anchor: "zakat-past-years-browser"), notice: t(".saved")
    else
      render_past_years_with_errors(@payment)
    end
  end

  def destroy
    payment = @assessment.payments.find(params[:id])
    payment.destroy!
    redirect_to zakat_report_past_years_path(year: payment.hawl_end_on.iso8601, anchor: "zakat-past-years-browser"), notice: t(".removed")
  end

  private
    def payment_year_confirmed?(date)
      return false unless past_year_date(date)

      @assessment.past_year_estimates.exists?(hawl_end_on: date) ||
        zakat_evaluation.past_years.any? { |year| year.end_on == date }
    end
end
