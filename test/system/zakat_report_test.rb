require "application_system_test_case"
require Rails.root.join("test/support/zakat_test_helper").to_s

# The report in a real browser: Reports → Zakat with accounts preselected,
# Account details for a partly owned USD account, scoped confirmations, the
# estimate with ISO codes, and the phone layout. Balances come from the real
# sync and rates from the cache, dated today (the browser shares the clock).
class ZakatReportTest < ApplicationSystemTestCase
  include ZakatTestHelper

  setup do
    ensure_tailwind_build
    Account::MarketDataImporter.any_instance.stubs(:import_all)
    today = Date.current
    @cash = zakat_account("Cash JOD", opening: 6_000, opened_on: today - 400)
    @usd = zakat_account("Savings USD", opening: 4_000, currency: "USD", subtype: "savings", opened_on: today - 400)
    seed_quote("USD", on: today, rate: "0.709")
    seed_gold_for_nisab(7_000, on: today)
    sign_in zakat_user
  end

  test "answers account details on the report and reaches an estimate in JOD" do
    visit reports_path
    click_on "Zakat"

    within "[data-testid=zakat-result]" do
      assert_text "Review needed"
    end
    assert_selector "[data-testid=zakat-account-row]", count: 2

    click_on "Savings USD"
    within "[data-testid=zakat-account-form]" do
      assert_no_field "My share (%)"
      choose "zakat_account_choice_ownership_partly_mine"
      fill_in "My share (%)", with: "40"
      assert_text "1,600.00 USD"
      assert_text "1,134.400 JOD"
      choose "zakat_account_choice_restricted_status_none"
      choose "zakat_account_choice_interest_status_none"
      click_on "Save"
    end
    assert_text "Savings USD updated."

    click_on "Cash JOD"
    within "[data-testid=zakat-account-form]" do
      choose "zakat_account_choice_ownership_all_mine"
      choose "zakat_account_choice_restricted_status_none"
      choose "zakat_account_choice_interest_status_none"
      click_on "Save"
    end

    click_on "Yes, it's all here"
    click_on "Yes, that's all"

    within "[data-testid=zakat-result]" do
      assert_text "Estimated Zakat"
      assert_text "178.360 JOD"
    end
    within "[data-testid=zakat-nisab]" do
      assert_text "Above Nisab"
      assert_text "Estimated from 85 g of 24k gold"
    end
    assert_no_text "PS-CASH-V1"

    page.driver.browser.manage.window.resize_to(375, 812)
    visit zakat_report_path
    assert_text "Estimated Zakat"
    overflow = page.evaluate_script("document.documentElement.scrollWidth - document.documentElement.clientWidth")
    assert_operator overflow, :<=, 0, "the report must not scroll sideways on a phone"
  end
end
