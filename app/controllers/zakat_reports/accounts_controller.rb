# One cash account's row in the user's Zakat report: included or not, the
# user's share (typed as a percentage or a JOD amount) and any unseparated
# bank interest in it. Saving the drawer answers both, so the account is
# complete once saved. Only accounts the method can read for the user are
# reachable; any other id is a plain 404.
class ZakatReports::AccountsController < ApplicationController
  include ZakatReportScoped
  include ZakatShareInput

  before_action :set_account
  before_action :load_value, only: %i[edit preview update]

  def edit
    @choice = existing_choice || new_choice(included: true)
  end

  # The other half of the share, worked out on the server: the JOD amount
  # for a percentage, or the percentage for an amount. Nothing is saved.
  def preview
    share = zakat_share_from_params(params, @base_jod)
    render partial: "zakat_reports/shares/preview", locals: { share: share, account: @account, balance: @balance, quote: @quote }
  end

  def update
    @choice = existing_choice || new_choice(included: true)
    values = params.require(:zakat_account_choice)

    if values.key?(:share_basis)
      # The drawer: share and interest, both required.
      @choice.assign_attributes(values.permit(:included, :ownership_effective_on, :interest_status, :interest_amount))
      if apply_zakat_share(@choice, values, @base_jod) && @choice.save(context: :cash_details)
        back_to_report(anchor: "zakat-accounts", notice: t(".saved", name: @account.name))
      else
        render :edit, status: :unprocessable_entity
      end
    else
      # The row's checkbox, or Add / Leave out.
      @choice.assign_attributes(values.permit(:included))
      @choice.save!
      back_to_report(anchor: "zakat-accounts")
    end
  end

  private
    def set_account
      @account = @assessment.eligible_accounts.find(params[:account_id])
    end

    def existing_choice
      ZakatAccountChoice.find_by(zakat_assessment_id: @assessment.id, account_id: @account.id)
    end

    # Built by id, so an unsaved choice never joins the report's own list.
    def new_choice(**attributes)
      ZakatAccountChoice.new(zakat_assessment_id: @assessment.id, account_id: @account.id, **attributes)
    end

    # The account's trusted balance on the report date and that date's rate.
    def load_value
      evaluation = zakat_evaluation
      reading = evaluation.cash_reader.read_on(@account, @assessment.as_of_date)
      @balance = reading.balance
      @quote = evaluation.rates.quote(@account.currency, on: @assessment.as_of_date)
      @base_jod = zakat_share_base_jod(@balance, @quote)
    end
end
