# The signed-in user's Zakat report in Reports. It reads Current.user's own
# report and takes no record id, so one member can never reach another's.
class ZakatReportsController < ApplicationController
  include ZakatReportScoped

  before_action :set_breadcrumbs, only: :show

  def show
    @evaluation = zakat_evaluation
    @unsupported_accounts = ZakatAssessment.unsupported_owned_accounts_for(Current.user).alphabetically.to_a
    # Rates are fetched in the background; the page refreshes when they land.
    if @evaluation.missing_quotes.any? || @evaluation.needs_rate_series?
      ZakatRatesJob.perform_later(@assessment)
    end
  end

  # Scoped confirmations: each covers one thing on the report date the page
  # showed, and only what the user was shown (the page sends that date and a
  # fingerprint of it). If the report date, an account or a debt changed in
  # between, nothing is confirmed.
  def update
    case params[:confirm]
    when "coverage"
      if @assessment.confirm_coverage_as_shown(shown_on: params[:as_of_date], fingerprint: params[:fingerprint])
        back_to_report(anchor: "zakat-accounts", notice: t(".coverage_confirmed"))
      else
        back_to_report(anchor: "zakat-accounts", alert: t(".changed_since_shown"))
      end
    when "debts"
      if @assessment.confirm_debts_as_shown(shown_on: params[:as_of_date], fingerprint: params[:fingerprint], today: Date.current)
        back_to_report(anchor: "zakat-debts", notice: t(".debts_confirmed"))
      else
        back_to_report(anchor: "zakat-debts", alert: t(".changed_since_shown"))
      end
    else
      back_to_report
    end
  end

  private
    def set_breadcrumbs
      @breadcrumbs = [
        [ t("breadcrumbs.home"), root_path ],
        [ t("breadcrumbs.reports"), reports_path ],
        [ t("zakat_reports.title"), nil ]
      ]
    end
end
