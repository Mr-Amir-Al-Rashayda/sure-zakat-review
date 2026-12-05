require "application_system_test_case"
require Rails.root.join("test/support/zakat_test_helper").to_s

# The report in a real browser: Reports → Zakat with cash accounts
# preselected, Account details with the share typed as a percentage and the
# JOD amount filled in by the server, the review list emptying as answers are
# saved, a property marked as held for sale, the estimate with ISO codes, and
# the phone layout. Balances come from the real sync and rates from the cache,
# dated today (the browser shares the clock).
class ZakatReportTest < ApplicationSystemTestCase
  include ZakatTestHelper

  setup do
    ensure_tailwind_build
    Account::MarketDataImporter.any_instance.stubs(:import_all)
    ZakatAssessment::Rates.stubs(:series_fetched?).returns(true)
    today = Date.current
    @cash = zakat_account("Cash JOD", opening: 6_000, opened_on: today - 400)
    @usd = zakat_account("Savings USD", opening: 4_000, currency: "USD", subtype: "savings", opened_on: today - 400)
    @land = zakat_asset("Land for sale", value: 2_000, opened_on: today - 400)
    seed_quote("USD", on: today, rate: "0.709")
    seed_series("USD", rate: "0.709", from: today - 410, to: today)
    seed_series("XAU", rate: gold_per_ounce_for(7_000), from: today - 410, to: today)
    seed_quote("XAU", on: today, rate: gold_per_ounce_for(7_000))
    sign_in zakat_user
  end

  test "answers account and property details on the report and reaches an estimate in JOD" do
    visit reports_path
    click_on "Zakat"

    within "[data-testid=zakat-result]" do
      assert_text "Review needed"
      assert_text "Set how much of Savings USD is yours."
    end
    assert_selector "[data-testid=zakat-account-row]", count: 2

    click_on "Savings USD"
    within "[data-testid=zakat-account-form]" do
      fill_in "My share (%)", with: "40"
      assert_text "1,134.400 JOD"
      assert_field "Your share (JOD)", with: "1134.4"
      choose "zakat_account_choice_interest_status_none"
      click_on "Save"
    end
    assert_text "Savings USD updated."
    within "[data-testid=zakat-result]" do
      assert_no_text "Savings USD"
    end

    click_on "Cash JOD"
    within "[data-testid=zakat-account-form]" do
      fill_in "Your share (JOD)", with: "6000"
      assert_text "100%"
      assert_field "My share (%)", with: "100"
      choose "zakat_account_choice_interest_status_none"
      click_on "Save"
    end
    assert_text "Cash JOD updated."

    within "[data-testid=zakat-assets]" do
      click_on "Set purpose"
    end
    within "[data-testid=zakat-asset-form]" do
      choose "zakat_account_choice_purpose_trade"
      fill_in "My share (%)", with: "50"
      click_on "Save"
    end
    within "[data-testid=zakat-assets]" do
      assert_text "1,000.000 JOD"
    end

    click_on "Yes, it's all here"
    click_on "Yes, that's all"

    within "[data-testid=zakat-result]" do
      assert_text "Estimated Zakat"
      assert_text "203.360 JOD" # (6,000 + 1,134.4 + 1,000) × 2.5%
    end
    within "[data-testid=zakat-nisab]" do
      assert_text "Above Nisab"
      assert_text "You're 1,134.400 JOD above Nisab." # 8,134.4 against 7,000
      assert_selector "[data-testid=zakat-nisab-bar-wealth]", text: /Your eligible wealth\s+8,134\.400 JOD/
      assert_selector "[data-testid=zakat-nisab-bar-threshold]", text: /Nisab threshold\s+7,000\.000 JOD/
      assert_text "Nisab = 85 g of 24k gold"
    end
    # Review past years: once, beside the day-by-day chart.
    assert_selector "[data-testid=zakat-past-years-link]", count: 1
    within("[data-testid=zakat-hawl-chart]") { assert_link "Review past years", href: zakat_report_past_years_path }
    assert_no_text "PS-CASH-V1"

    # The day-by-day chart draws, and the keyboard moves its readout.
    chart = find("[data-zakat-hawl-chart-target=canvas] svg")
    assert_selector "[data-zakat-hawl-chart-target=canvas] svg path", minimum: 3
    # The report date (solid) and the Hawl's completion (dashed) read apart, each with its date.
    within("[data-zakat-hawl-chart-target=canvas]") do
      assert_selector "svg text", text: /\AReport date · \d{1,2} [A-Z][a-z]{2} \d{4}\z/
      assert_selector "svg text", text: /\AHawl completes · \d{1,2} [A-Z][a-z]{2} \d{4}\z/
      assert_selector "svg line[stroke-dasharray='4 3']", minimum: 1, visible: :all # a vertical hairline has no width
    end
    chart.send_keys(:arrow_left)
    within "[data-testid=zakat-hawl-chart]" do
      assert_selector ".chart-tooltip", text: "Your wealth"
      assert_selector ".chart-tooltip", text: "Above Nisab by"
    end

    page.driver.browser.manage.window.resize_to(375, 812)
    visit zakat_report_path
    assert_text "Estimated Zakat"
    overflow = page.evaluate_script("document.documentElement.scrollWidth - document.documentElement.clientWidth")
    assert_operator overflow, :<=, 0, "the report must not scroll sideways on a phone"
    within("[data-testid=zakat-nisab]") do
      assert_text "You're 1,134.400 JOD above Nisab."
      assert_selector "[data-testid=zakat-nisab-bar-wealth]", text: "Your eligible wealth"
    end
  end

  test "Add cash held elsewhere saves through Sure's Add account flow and comes back to the report" do
    visit zakat_report_path
    within("#zakat-accounts") { click_on "Add cash held elsewhere", match: :first } # the section header's button
    within "#modal" do
      click_on "Cash"
      click_on "Enter account balance"
      fill_in "Account name", with: "Cash at home"
      fill_in "account[balance]", with: "750"
      find("form [type=submit]").click
    end

    assert_current_path zakat_report_path
    within "[data-testid=zakat-new-accounts]" do
      assert_text "Cash at home"
      click_on "Add"
    end
    within "[data-testid=zakat-account-rows]" do
      assert_text "Cash at home"
    end
    assert_no_selector "[data-testid=zakat-new-accounts]", text: "Cash at home"
    assert zakat_user.family.accounts.find_by!(name: "Cash at home").manual?
  end
end
