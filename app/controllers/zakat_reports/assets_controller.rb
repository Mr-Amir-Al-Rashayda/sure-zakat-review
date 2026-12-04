# One property or vehicle in the user's Zakat report: why it is held and,
# for stock held for sale, the user's share of its value. Only the user's
# own properties and vehicles are reachable; any other id is a plain 404.
class ZakatReports::AssetsController < ApplicationController
  include ZakatReportScoped
  include ZakatShareInput

  before_action :set_account
  before_action :load_value, only: %i[edit preview update]

  def edit
    @choice = existing_choice || new_choice
  end

  def preview
    share = zakat_share_from_params(params, @base_jod)
    render partial: "zakat_reports/shares/preview", locals: { share: share, account: @account, balance: @balance, quote: @quote }
  end

  def update
    @choice = existing_choice || new_choice
    values = params.require(:zakat_account_choice)
    @choice.assign_attributes(values.permit(:purpose, :ownership_effective_on))

    share_read = !@choice.purpose_trade? || apply_zakat_share(@choice, values, @base_jod)
    if share_read && @choice.save(context: :asset_details)
      back_to_report(anchor: "zakat-assets", notice: t(".saved", name: @account.name))
    else
      render :edit, status: :unprocessable_entity
    end
  end

  private
    def set_account
      @account = @assessment.eligible_assets.find(params[:account_id])
    end

    def existing_choice
      ZakatAccountChoice.find_by(zakat_assessment_id: @assessment.id, account_id: @account.id)
    end

    # A property or vehicle is not "included" like a cash account; its
    # purpose decides whether it counts.
    def new_choice
      ZakatAccountChoice.new(zakat_assessment_id: @assessment.id, account_id: @account.id, included: false)
    end

    # Its value on the report date from Sure's valuations, and that date's rate.
    def load_value
      evaluation = zakat_evaluation
      @reading = evaluation.cash_reader.read_asset(@account, @assessment.as_of_date)
      @balance = @reading.balance
      @quote = evaluation.rates.quote(@account.currency, on: @assessment.as_of_date)
      @base_jod = zakat_share_base_jod(@balance, @quote)
    end
end
