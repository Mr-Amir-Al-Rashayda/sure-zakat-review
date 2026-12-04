require "test_helper"
require Rails.root.join("test/support/zakat_test_helper").to_s

# The report's requests: who can see and change what (spec §16, T41–T43,
# T57), first visit, saving, reconfirmation and the result states.
class ZakatReportsControllerTest < ActionDispatch::IntegrationTest
  include ZakatTestHelper

  setup do
    setup_zakat_clock
    @cash = zakat_account("Cash", opening: 10_000, opened_on: Date.new(2025, 12, 1))
    sign_in zakat_user
  end

  def valid_params(account_ids: [ @cash.id ], **overrides)
    {
      zakat_assessment: {
        as_of_date: "2026-12-04", account_ids: account_ids,
        ownership_status: "confirmed", coverage_status: "complete",
        restricted_funds_status: "none", interest_status: "none",
        nisab_kind: "published", nisab_amount: "7000", nisab_source_title: "Synthetic test Nisab",
        nisab_applicability_confirmed: "1", debt_status: "none",
        hawl_start_date: "2025-12-15", hawl_due_date: "2026-12-04",
        hawl_start_status: "confirmed", hawl_depletion_status: "not_depleted"
      }.merge(overrides)
    }
  end

  test "the Reports page links to the Zakat report" do
    get reports_path
    assert_response :success
    assert_select "a[href=?]", zakat_report_path
  end

  test "T57 the first visit shows setup and saves nothing, without asking for religion" do
    member_cash = zakat_account("Member cash", opening: 9_000, opened_on: Date.new(2025, 12, 1), owner: users(:family_member))
    zakat_assessment_for([ member_cash ], user: users(:family_member))

    assert_no_difference -> { ZakatAssessment.count } do
      get zakat_report_path
    end
    assert_response :success
    assert_select "a[href=?]", new_zakat_report_path
    assert_select "[data-testid=zakat-result]", count: 0, message: "another member's report is never shown"

    get new_zakat_report_path
    assert_response :success
    assert_no_match(/religio/i, response.body)
    # Sure's sidebar may list the account (it is shared by default); the form
    # never offers it, as it is not this user's own.
    form = css_select("[data-testid=zakat-form]").first
    assert_no_match(/Member cash/, form.to_html, "another member's accounts are not offered")
  end

  test "saves the setup and shows the amount due with its breakdown" do
    post zakat_report_path, params: valid_params
    assert_redirected_to zakat_report_path

    follow_redirect!
    assert_response :success
    assert_select "[data-testid=zakat-amount]", text: /250\.000/
    assert_match "PS-CASH-V1", response.body
    assert_select "td", text: "Cash"
  end

  test "keeps the answers and shows the errors when the setup is invalid" do
    post zakat_report_path, params: valid_params(as_of_date: "2026-12-11", nisab_source_title: "Kept title")
    assert_response :unprocessable_entity
    assert_select "input[name='zakat_assessment[nisab_source_title]'][value=?]", "Kept title"
    assert_select "#zakat_as_of_date_error"
  end

  test "T42 an account id from another family is refused without naming it" do
    elsewhere = Account.create!(
      family: families(:empty), owner: users(:empty), name: "Secret elsewhere", balance: 1, currency: "JOD",
      accountable: Depository.new(subtype: "checking")
    )

    assert_no_difference -> { ZakatAssessment.count } do
      post zakat_report_path, params: valid_params(account_ids: [ @cash.id, elsewhere.id ])
    end
    assert_response :unprocessable_entity
    assert_no_match(/Secret elsewhere/, response.body)
  end

  test "T41 an account another member shared with this user is refused" do
    shared = zakat_account("Partner cash", opening: 6_000, opened_on: Date.new(2026, 1, 1), owner: users(:family_member))
    shared.account_shares.find_or_initialize_by(user: zakat_user).update!(permission: "full_control", include_in_finances: true)

    post zakat_report_path, params: valid_params(account_ids: [ shared.id ])
    assert_response :unprocessable_entity
    assert_nil zakat_user.reload.zakat_assessment
  end

  test "T43 an account revoked after saving leaves the report incomplete with no details" do
    shared_then_mine = @cash
    post zakat_report_path, params: valid_params
    shared_then_mine.update!(owner: users(:family_member))

    get zakat_report_path
    assert_response :success
    assert_select "[data-testid=zakat-reasons]", text: /Review your account selection/
    assert_select "[data-testid=zakat-amount]", count: 0
    assert_select "td", text: "Cash", count: 0
  end

  test "each member edits only their own inputs" do
    member_cash = zakat_account("Member cash", opening: 9_000, opened_on: Date.new(2025, 12, 1), owner: users(:family_member))
    member_assessment = zakat_assessment_for([ member_cash ], user: users(:family_member))
    post zakat_report_path, params: valid_params

    patch zakat_report_path, params: valid_params(nisab_amount: "8000")

    assert_equal BigDecimal("7000"), member_assessment.reload.nisab_amount
    assert_equal BigDecimal("8000"), zakat_user.zakat_assessment.reload.nisab_amount
  end

  test "T12 changing the date asks for the confirmations again before an amount" do
    post zakat_report_path, params: valid_params

    patch zakat_report_path, params: valid_params(as_of_date: "2026-12-01", hawl_due_date: "2026-12-01")
    assert_redirected_to edit_zakat_report_path
    follow_redirect!
    assert_match "Confirm your statements again", response.body

    get zakat_report_path
    assert_select "[data-testid=zakat-amount]", count: 0
    assert_select "[data-testid=zakat-reasons]", text: /Confirm them again/

    # Saving again for the same scope confirms it.
    patch zakat_report_path, params: valid_params(as_of_date: "2026-12-01", hawl_due_date: "2026-12-01")
    assert_redirected_to zakat_report_path
    follow_redirect!
    assert_select "[data-testid=zakat-amount]", text: /250\.000/
  end

  test "below Nisab shows a verified zero, unknown debt shows no amount" do
    post zakat_report_path, params: valid_params(nisab_amount: "10000.001")
    follow_redirect!
    assert_select "[data-testid=zakat-amount]", text: /0\.000/
    assert_match "Below Nisab", response.body

    patch zakat_report_path, params: valid_params(debt_status: "unknown")
    follow_redirect!
    assert_select "[data-testid=zakat-amount]", count: 0
    assert_select "[data-testid=zakat-reasons]", text: /Debt due on this date is unknown/
  end

  test "an updating balance shows the updating state, not the earlier amount" do
    post zakat_report_path, params: valid_params
    add_entry(@cash, date: Date.new(2026, 6, 1), amount: 2_000).sync_account_later

    get zakat_report_path
    assert_select "[data-testid=zakat-amount]", count: 0
    assert_match "Balances are being updated", response.body
  end

  test "Arabic copy renders right to left on this page" do
    post zakat_report_path, params: valid_params
    get zakat_report_path(locale: "ar")
    assert_response :success
    assert_select "div[dir=rtl][lang=ar]"
    assert_match "زكاة النقد المسجل", response.body
  end
end
