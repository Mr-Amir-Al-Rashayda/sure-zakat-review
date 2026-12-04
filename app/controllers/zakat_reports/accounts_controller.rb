# One account's row in the user's Zakat report: include it or not, how much
# of it is the user's, and any restricted funds or interest in that share.
# Only accounts the method can read for the user are reachable; any other id
# is a plain 404.
class ZakatReports::AccountsController < ApplicationController
  include ZakatReportScoped

  before_action :set_account
  before_action :load_line, only: %i[edit preview update]

  def edit
    @choice = existing_choice || new_choice(included: true)
  end

  # A server-rendered preview of the share in the drawer, using the same
  # formatter and rate as the report. Nothing is saved.
  def preview
    choice = new_choice(ownership: "partly_mine", share_percent: params[:share_percent])
    choice.valid?
    render partial: "zakat_reports/accounts/share_preview",
           locals: { choice: choice, balance: @balance, quote: @quote, account: @account }
  end

  def update
    @choice = existing_choice || new_choice(included: true)
    @choice.assign_attributes(choice_params)

    if @choice.save
      back_to_report(anchor: "zakat-accounts", notice: t(".saved", name: @account.name))
    else
      render :edit, status: :unprocessable_entity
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

    # The account's line in the report as saved, for its balance and rate.
    def load_line
      @line = zakat_evaluation.account_lines.find { |line| line.account.id == @account.id }
      @quote = @line&.quote || @evaluation.rates.quote(@account.currency, on: @assessment.as_of_date)
      @balance = @line&.reading&.balance
    end

    def choice_params
      params.require(:zakat_account_choice).permit(
        :included, :ownership, :share_percent, :ownership_effective_on,
        :restricted_status, :restricted_amount, :interest_status, :interest_amount
      )
    end
end
