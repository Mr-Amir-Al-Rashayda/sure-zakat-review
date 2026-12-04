# The "Zakat on recorded cash" report in Reports. Each user has their own
# saved inputs (Current.user.zakat_assessment); nothing here takes a record id,
# so one member can never reach another's report.
class ZakatReportsController < ApplicationController
  before_action :set_assessment
  before_action :redirect_to_setup, only: %i[edit update], unless: -> { @assessment }
  before_action :set_breadcrumbs

  # First visit shows what the report covers and a setup action; it creates
  # nothing until the user saves.
  def show
    @evaluation = @assessment&.evaluation
  end

  def new
    return redirect_to edit_zakat_report_path if @assessment

    @assessment = Current.user.build_zakat_assessment(as_of_date: Date.current)
    load_form_options
  end

  def create
    return redirect_to edit_zakat_report_path if @assessment

    @assessment = Current.user.build_zakat_assessment(assessment_params)

    if @assessment.valid?
      # A first setup answers every confirmation for the scope on screen.
      attest(@assessment)
      @assessment.save!
      redirect_to zakat_report_path, notice: t(".saved")
    else
      load_form_options
      render :new, status: :unprocessable_entity
    end
  end

  def edit
    load_form_options
  end

  def update
    previous_scope = @assessment.current_scope
    @assessment.assign_attributes(assessment_params)

    unless @assessment.valid?
      load_form_options
      return render :edit, status: :unprocessable_entity
    end

    if @assessment.current_scope == previous_scope
      attest(@assessment)
      @assessment.save!
      redirect_to zakat_report_path, notice: t(".saved")
    else
      # The confirmations on screen were given for the previous date or
      # accounts. Keep the new scope, but ask for them again before any
      # amount is called due (spec §6.2).
      @assessment.save!
      redirect_to edit_zakat_report_path, alert: t(".reconfirm")
    end
  end

  private
    def set_assessment
      @assessment = Current.user.zakat_assessment
    end

    def redirect_to_setup
      redirect_to new_zakat_report_path
    end

    def set_breadcrumbs
      @breadcrumbs = [
        [ t("breadcrumbs.home"), root_path ],
        [ t("breadcrumbs.reports"), reports_path ],
        [ t("zakat_reports.title"), nil ]
      ]
    end

    def load_form_options
      @eligible_accounts = ZakatAssessment.eligible_accounts_for(Current.user).includes(:accountable).alphabetically
      @unsupported_accounts = ZakatAssessment.unsupported_owned_accounts_for(Current.user).alphabetically
    end

    def attest(assessment)
      start_balance = if assessment.hawl_start_date.present?
        ZakatAssessment::CashReader.new(assessment).pool_balance_on(assessment.hawl_start_date)
      end
      assessment.attest!(hawl_start_balance: start_balance)
    end

    def assessment_params
      params.require(:zakat_assessment).permit(
        :as_of_date,
        :ownership_status, :coverage_status, :restricted_funds_status, :interest_status,
        :nisab_amount, :nisab_kind, :nisab_source_title, :nisab_source_url, :nisab_source_date,
        :nisab_applicability_confirmed,
        :debt_status, :debt_amount,
        :hawl_start_date, :hawl_due_date, :hawl_start_status, :hawl_depletion_status,
        :hawl_restart_date, :hawl_restart_due_date,
        account_ids: []
      )
    end
end
