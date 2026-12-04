require "application_system_test_case"
require Rails.root.join("test/support/zakat_test_helper").to_s

# The report journey in a real browser: Reports → Zakat → setup → result,
# then the conditional debt field. Balances come from the real sync.
class ZakatReportTest < ApplicationSystemTestCase
  include ZakatTestHelper

  setup do
    ensure_tailwind_build
    Account::MarketDataImporter.any_instance.stubs(:import_all)
    # Real time here: the browser and the server share the clock.
    @as_of = Date.current - 6
    @cash = zakat_account("Zakat cash", opening: 10_000, opened_on: Date.current - 400)
    sign_in users(:family_admin)
  end

  test "sets up the report from Reports and sees the amount due with its breakdown" do
    visit reports_path
    click_on "Zakat"

    assert_text "Zakat on recorded cash"
    click_on "Set up Zakat report"

    fill_in "zakat_assessment_as_of_date", with: @as_of
    check "zakat_account_#{@cash.id}"
    choose "zakat_assessment_ownership_status_confirmed"
    choose "zakat_assessment_coverage_status_complete"
    choose "zakat_assessment_restricted_funds_status_none"
    choose "zakat_assessment_interest_status_none"
    choose "zakat_assessment_nisab_kind_published"
    fill_in "zakat_assessment_nisab_amount", with: "7000"
    fill_in "zakat_assessment_nisab_source_title", with: "Synthetic test Nisab"
    check "zakat_assessment_nisab_applicability_confirmed"

    assert_no_field "zakat_assessment_debt_amount"
    choose "zakat_assessment_debt_status_confirmed"
    assert_field "zakat_assessment_debt_amount" # appears only for a confirmed debt
    choose "zakat_assessment_debt_status_none"
    assert_no_field "zakat_assessment_debt_amount"

    fill_in "zakat_assessment_hawl_start_date", with: @as_of - 354
    fill_in "zakat_assessment_hawl_due_date", with: @as_of
    choose "zakat_assessment_hawl_start_status_confirmed"
    choose "zakat_assessment_hawl_depletion_status_not_depleted"

    click_on "Save and view report"

    within "[data-testid=zakat-result]" do
      assert_text "Zakat due on this date under PS-CASH-V1"
      assert_text "250.000"
    end
    assert_text "How it was calculated"
    assert_text "Zakat cash"
    assert_text "PS-CASH-V1"
  end
end
